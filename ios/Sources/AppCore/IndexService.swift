import Foundation
import Combine
import PTPCore

public struct IndexSyncState: Equatable {
    public var syncing: Bool
    public var cardsTotal: Int
    public var cardsDone: Int
    public var loadingInfo: Bool
    public var loadedCount: Int
    public var totalToLoad: Int
    public var lastMessage: String

    public init(syncing: Bool = false, cardsTotal: Int = 0, cardsDone: Int = 0, loadingInfo: Bool = false,
                loadedCount: Int = 0, totalToLoad: Int = 0, lastMessage: String = "尚未读取相机索引") {
        self.syncing = syncing
        self.cardsTotal = cardsTotal
        self.cardsDone = cardsDone
        self.loadingInfo = loadingInfo
        self.loadedCount = loadedCount
        self.totalToLoad = totalToLoad
        self.lastMessage = lastMessage
    }
}

/// Incremental, crash-safe camera indexer. Port of Android `IndexRepository.kt`.
///
/// 1. Handle enumeration is cheap; missing handles become skeleton rows immediately so the grid
///    has the right count/order on the first frame after connecting.
/// 2. ObjectInfo + fingerprints are filled in the background at the lowest scheduler priority,
///    newest handles first; every row is persisted so reconnect/relaunch resumes with zero rework.
public final class IndexService: ObservableObject {
    public static let tag = "Index"

    @Published public private(set) var state = IndexSyncState()

    private let lock = NSLock()
    private var storedState = IndexSyncState()
    private var generation = 0
    private let queue = DispatchQueue(label: "z50ii.index")
    private var cancellables = Set<AnyCancellable>()

    private let db: AppDatabase
    private let connection: ConnectionService
    private let scheduler: PtpScheduler
    private let log: DiagnosticLog

    /// Called for handles that appear on an already-indexed card (incremental additions only).
    public var onNewHandle: ((_ cameraKey: String, _ storageId: Int64, _ handle: Int) -> Void)?

    public init(db: AppDatabase, connection: ConnectionService, scheduler: PtpScheduler, log: DiagnosticLog,
                onNewHandle: ((_ cameraKey: String, _ storageId: Int64, _ handle: Int) -> Void)? = nil) {
        self.db = db
        self.connection = connection
        self.scheduler = scheduler
        self.log = log
        self.onNewHandle = onNewHandle
        connection.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] st in self?.handleConnectionState(st) }
            .store(in: &cancellables)
    }

    public var currentState: IndexSyncState {
        lock.lock(); defer { lock.unlock() }
        return storedState
    }

    /// Manual refresh (also restarts a sync that ended in an error/disconnect while still connected).
    public func refresh() {
        log.i(IndexService.tag, "手动刷新相机索引")
        guard case .connected = connection.currentState else { return }
        startSync()
    }

    // MARK: - private

    private func handleConnectionState(_ st: ConnectionState) {
        switch st {
        case .connected:
            startSync()
        default:
            lock.lock()
            generation += 1
            lock.unlock()
            publish { s in
                s.syncing = false
                s.loadingInfo = false
                s.lastMessage = "等待连接相机"
            }
        }
    }

    private func startSync() {
        lock.lock()
        generation += 1
        let gen = generation
        lock.unlock()
        queue.async { [weak self] in self?.runSync(gen: gen) }
    }

    private func isCurrent(_ gen: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return generation == gen
    }

    private func publish(_ mutate: (inout IndexSyncState) -> Void) {
        lock.lock()
        mutate(&storedState)
        let snapshot = storedState
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.state = snapshot
        }
    }

    private func runSync(gen: Int) {
        guard isCurrent(gen), case .connected(let info) = connection.currentState else { return }
        let cameraKey = info.cameraKey
        let cardIds = info.cardIds
        let started = nowMs()
        publish { s in
            s = IndexSyncState(syncing: true, cardsTotal: cardIds.count, lastMessage: "正在读取存储卡句柄…")
        }
        var totalHandles = 0
        for (cardIndex, cardId) in cardIds.enumerated() {
            guard isCurrent(gen) else { return }
            let handles: [Int]
            do {
                handles = try scheduler.submit(priority: PtpScheduler.priorityIndex) { client in
                    try client.getObjectHandles(cardId, format: 0, parent: 0)
                }.wait()
            } catch {
                guard isCurrent(gen) else { return }
                log.e(IndexService.tag, "读取句柄失败 card=0x\(String(cardId, radix: 16))", error)
                publish { s in
                    s.cardsDone = cardIndex + 1
                    s.lastMessage = "读取存储卡 0x\(String(cardId, radix: 16)) 失败：\(error.localizedDescription)"
                }
                continue
            }
            do {
                let now = nowMs()
                let existing = Set(try db.objectHandles(cameraKey: cameraKey, storageId: cardId))
                let present = Set(handles)
                let newOnes = handles.filter { !existing.contains($0) }
                var idx = 0
                while idx < newOnes.count {
                    let chunk = Array(newOnes[idx..<min(idx + 500, newOnes.count)])
                    try db.insertSkeletons(cameraKey: cameraKey, storageId: cardId, handles: chunk, now: now)
                    idx += 500
                }
                // Skip initial bulk import; only incremental additions are "newly introduced" and watched.
                if !existing.isEmpty {
                    for h in newOnes { onNewHandle?(cameraKey, cardId, h) }
                }
                let removed = existing.filter { !present.contains($0) }
                if !removed.isEmpty {
                    try db.deleteHandles(cameraKey: cameraKey, storageId: cardId, handles: Array(removed))
                }
                totalHandles += handles.count
                log.i(IndexService.tag, "卡 0x\(String(cardId, radix: 16))：句柄 \(handles.count)，新增 \(newOnes.count)，移除 \(removed.count)")
                publish { s in
                    s.syncing = true
                    s.cardsDone = cardIndex + 1
                    s.totalToLoad = totalHandles
                    s.lastMessage = "已读取存储卡 \(cardIndex + 1)/\(cardIds.count)（\(handles.count) 个对象）"
                }
            } catch {
                log.w(IndexService.tag, "写入索引失败：\(error.localizedDescription)")
            }
        }
        guard isCurrent(gen) else { return }

        let refs: [HandleRef]
        do {
            refs = try db.unloadedRefs(cameraKey: cameraKey)
        } catch {
            log.w(IndexService.tag, "读取待补全列表失败：\(error.localizedDescription)")
            return
        }
        publish { s in
            s.loadingInfo = true
            s.totalToLoad = refs.count
            s.loadedCount = 0
            s.lastMessage = refs.isEmpty ? "索引已是新的" : "后台读取照片信息 0/\(refs.count)"
        }
        var loaded = 0
        var failed = 0
        for ref in refs {
            guard isCurrent(gen) else { return }
            do {
                let objInfo = try scheduler.submit(priority: PtpScheduler.priorityIndex) { client in
                    try client.getObjectInfo(ref.handle)
                }.wait()
                guard isCurrent(gen) else { return }
                let ext = MediaKinds.extensionOf(objInfo.filename, objInfo.format)
                let kind = MediaKinds.kindOf(ext, objInfo.format)
                let fp = LogicalFingerprint.of(filename: objInfo.filename, size: objInfo.compressedSize)
                let record = CameraObjectRecord(
                    cameraKey: cameraKey, storageId: ref.storageId, handle: ref.handle,
                    filename: objInfo.filename, ext: ext, format: objInfo.format, kind: kind.rawValue,
                    size: objInfo.compressedSize, width: Int(objInfo.imagePixWidth), height: Int(objInfo.imagePixHeight),
                    protection: objInfo.protectionStatus,
                    captureTimeMs: PtpDatasets.parseCaptureTimeMs(objInfo.captureDate),
                    captureDate: objInfo.captureDate, thumbSize: objInfo.thumbCompressedSize,
                    infoLoaded: true, fingerprint: fp, imported: false, importedSha256: nil, updatedAt: nowMs()
                )
                try db.updateObjectInfo(record)
                loaded += 1
                if loaded % 3 == 0 || loaded == refs.count {
                    let loadedSnapshot = loaded
                    let total = refs.count
                    publish { s in
                        s.loadedCount = loadedSnapshot
                        s.lastMessage = "后台读取照片信息 \(loadedSnapshot)/\(total)"
                    }
                }
            } catch let e as PtpException {
                failed += 1
                if e.code == Ptp.RESP_INVALID_OBJECT_HANDLE {
                    try? db.deleteHandles(cameraKey: cameraKey, storageId: ref.storageId, handles: [ref.handle])
                }
                if failed <= 3 {
                    log.w(IndexService.tag, "GetObjectInfo 失败 handle=\(ref.handle): \(Ptp.responseName(e.code))")
                }
            } catch {
                guard isCurrent(gen) else { return }
                log.w(IndexService.tag, "后台信息读取被中断：\(error.localizedDescription)")
                publish { s in
                    s.syncing = false
                    s.loadingInfo = false
                    s.lastMessage = "连接中断，重连后自动继续读取索引（已读取 \(loaded) 项）"
                }
                return
            }
        }
        guard isCurrent(gen) else { return }
        let elapsed = nowMs() - started
        let finalLoaded = loaded
        let finalFailed = failed
        let finalHandles = totalHandles
        publish { s in
            s = IndexSyncState(
                syncing: false, cardsTotal: cardIds.count, cardsDone: cardIds.count,
                loadingInfo: false, loadedCount: finalLoaded, totalToLoad: refs.count,
                lastMessage: finalFailed > 0
                    ? "索引完成：\(finalHandles) 个对象，读取信息 \(finalLoaded) 项，失败 \(finalFailed) 项（\(elapsed)ms）"
                    : "索引完成：\(finalHandles) 个对象，读取信息 \(finalLoaded) 项（\(elapsed)ms）"
            )
        }
        log.i(IndexService.tag, "索引同步完成 total=\(totalHandles) loaded=\(loaded) failed=\(failed) elapsed=\(elapsed)ms")
    }
}