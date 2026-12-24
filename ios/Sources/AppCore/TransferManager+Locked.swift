import Foundation
import PTPCore

// Locked-content mode (port of the "Locked-content mode" region of Android `TransferManager.kt`).
// Baseline initialization, fast-path enqueue, full scan, protection refresh, event/poll watchers.

extension TransferManager {

    // MARK: - Public API

    public func watchNewHandle(cameraKey: String, storageId: Int64, handle: Int) {
        guard !cameraKey.isEmpty else { return }
        watchLock.lock()
        watchTargets[WatchTarget(cameraKey: cameraKey, storageId: storageId, handle: handle)] = nowMs()
        watchLock.unlock()
    }

    public func watchNewObject(_ obj: CameraObjectRecord) {
        watchNewHandle(cameraKey: obj.cameraKey, storageId: obj.storageId, handle: obj.handle)
    }

    public func setLockedPageVisible(_ visible: Bool) {
        let becameVisible = visible && !lockedPageVisible
        lockedPageVisible = visible
        guard becameVisible else { return }
        // Opening the page should not wait for the next poll tick: check new handles and the newest
        // cached rows immediately (photos shot a moment ago are often locked after being cached).
        lockedRotateCursor = 0
        if case .connected = connection.currentState {
            if currentRuntime.running || currentLockedState.scanning { return }
            scanQueue.async { [weak self] in self?.pollLockedChanges() }
        }
    }

    public func startLockedScan(forceFullScan: Bool = false) {
        scanLock.lock()
        if scanningLocked {
            scanLock.unlock()
            return
        }
        scanningLocked = true
        scanLock.unlock()
        scanQueue.async { [weak self] in
            guard let self = self else { return }
            self.scanLocked(forceFullScan: forceFullScan)
            self.scanLock.lock()
            self.scanningLocked = false
            self.scanLock.unlock()
        }
    }

    /// Manually re-read every object's protection bit; updates cache only, does not enqueue downloads.
    public func refreshLockedStatus() {
        scanLock.lock()
        if scanningLocked {
            scanLock.unlock()
            return
        }
        scanningLocked = true
        scanLock.unlock()
        scanQueue.async { [weak self] in
            guard let self = self else { return }
            self.refreshAllProtectionStatus()
            self.scanLock.lock()
            self.scanningLocked = false
            self.scanLock.unlock()
        }
    }

    public func resetLockedBaseline() {
        scanQueue.async { [weak self] in
            guard let self = self, let cameraKey = self.connection.currentCameraKey else { return }
            try? self.db.clearBaseline(cameraKey: cameraKey)
            try? self.db.clearLockedStates(cameraKey: cameraKey)
            var s = self.currentLockedState
            s.lastResult = "已重置锁定基线。下次“重新核对相机”会把当时所有锁定项记为基线，不导入它们。"
            s.error = nil
            self.publishLocked(s)
            self.log.i(TransferManager.tag, "用户重置锁定基线 camera=\(cameraKey)")
        }
    }

    /// Background polling loop (started by AppModel, mirrors Android TransferManager init loop).
    public func startLockedPolling() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            while let self = self {
                let visible = self.lockedPageVisible
                let watchEmpty = self.watchTargetCount() == 0
                let interval: TimeInterval = (visible || !watchEmpty) ? 1.5 : 3.5
                Thread.sleep(forTimeInterval: interval)
                if !self.lockedPageVisible && !self.settings.current.lockedWatchEnabled && self.watchTargetCount() == 0 { continue }
                if case .connected = self.connection.currentState {} else { continue }
                if self.currentRuntime.running || self.currentLockedState.scanning { continue }
                self.scanLock.lock()
                let busy = self.scanningLocked
                self.scanLock.unlock()
                if busy { continue }
                self.scanQueue.async { [weak self] in self?.pollLockedChanges() }
            }
        }
    }

    func watchTargetCount() -> Int {
        watchLock.lock(); defer { watchLock.unlock() }
        return watchTargets.count
    }

    // MARK: - Protection refresh

    func refreshAllProtectionStatus() {
        guard case .connected(let st) = connection.currentState else {
            publishLocked(LockedScanState(error: "请先连接相机，再刷新锁定状态。"))
            return
        }
        let cameraKey = st.cameraKey
        do {
            publishLocked(LockedScanState(scanning: true, phase: "正在读取存储卡…"))
            var refs: [HandleRef] = []
            for card in st.cardIds {
                let handles = try scheduler.submit(priority: PtpScheduler.priorityProtection) { c in
                    try c.getObjectHandles(card, format: 0, parent: 0)
                }.wait()
                refs.append(contentsOf: handles.map { HandleRef(storageId: card, handle: $0) })
            }
            let total = refs.count
            publishLocked(LockedScanState(scanning: true, total: total, phase: "正在刷新锁定 0/\(total)"))
            var scanned = 0
            for ref in refs {
                do {
                    _ = try refreshObjectInfoLocked(cameraKey: cameraKey, storageHint: ref.storageId, handle: ref.handle)
                } catch {
                    log.w(TransferManager.tag, "刷新锁定状态中断：\(error.localizedDescription)")
                    if !(error is PtpException), connection.currentClient() != nil {
                        connection.recoverFromCommandFailure(error.localizedDescription)
                    }
                    publishLocked(LockedScanState(
                        scanning: false, scanned: scanned, total: total,
                        error: "刷新锁定被连接中断打断（\(scanned)/\(total)）。重连后再试一次。"
                    ))
                    return
                }
                scanned += 1
                if scanned % 8 == 0 || scanned == total {
                    publishLocked(LockedScanState(scanning: true, scanned: scanned, total: total, phase: "正在刷新锁定 \(scanned)/\(total)"))
                }
            }
            let protectedCount = ((try? db.protectedObjects(cameraKey: cameraKey)) ?? []).count
            publishLocked(LockedScanState(
                scanning: false, scanned: scanned, total: total, phase: "完成",
                lastResult: "锁定状态已刷新：核对 \(scanned) 项，锁定 \(protectedCount) 项。", error: nil
            ))
            log.i(TransferManager.tag, "手动刷新锁定状态完成 scanned=\(scanned) protected=\(protectedCount)")
        } catch {
            log.e(TransferManager.tag, "刷新锁定状态失败", error)
            publishLocked(LockedScanState(scanning: false, error: "刷新锁定状态失败：\(error.localizedDescription)"))
        }
    }

    // MARK: - Planning & full scan

    struct LockedEnqueueSummary {
        var protectedTotal = 0
        var added = 0
        var skippedQueue = 0
        var skippedBaseline = 0
        var skippedImported = 0
        var skippedFormat = 0
        var baselineRecorded = 0
    }

    func planAndEnqueueLocked(st: ConnectedInfo, cameraKey: String, protectedRows: [CameraObjectRecord]) -> LockedEnqueueSummary {
        let imported = (try? db.ledgerFingerprints(cameraKey: cameraKey)) ?? []
        var queued = (try? db.activeOrDoneFingerprints(cameraKey: cameraKey)) ?? []
        let settingsNow = settings.current
        let now = nowMs()
        var rowByKey: [String: CameraObjectRecord] = [:]
        for row in protectedRows { rowByKey["\(row.storageId):\(row.handle)"] = row }
        var toEnqueue: [CameraObjectRecord] = []
        var summary = LockedEnqueueSummary()
        for card in st.cardIds {
            let cardKey = "\(card)"
            let cardProtected = protectedRows.filter { $0.storageId == card }
            summary.protectedTotal += cardProtected.count
            let stateRow = try? db.lockedState(cameraKey: cameraKey, cardKey: cardKey)
            let baseline = Set((try? db.baselineFingerprints(cameraKey: cameraKey, cardKey: cardKey)) ?? [])
            let plan = LockedPlanner.plan(
                protectedObjects: cardProtected.map { $0.toMeta() },
                existingBaseline: baseline,
                baselineInitialized: stateRow?.initialized == true,
                importPreviouslyLocked: settingsNow.importPreviouslyLocked,
                importedFingerprints: imported,
                format: settingsNow.transferFormat,
                includeVideos: lockedIncludeVideos,
                alreadyQueuedFingerprints: queued
            )
            if !plan.baselineToRecord.isEmpty {
                try? db.insertBaseline(cameraKey: cameraKey, cardKey: cardKey, fingerprints: plan.baselineToRecord, now: now)
                try? db.putLockedState(LockedCardStateRecord(cameraKey: cameraKey, cardKey: cardKey, initialized: true, updatedAt: now))
                summary.baselineRecorded += plan.baselineToRecord.count
            }
            summary.skippedBaseline += plan.skippedByBaseline
            summary.skippedImported += plan.skippedImported
            summary.skippedFormat += plan.skippedByFormat
            for meta in plan.toTransfer {
                if let row = rowByKey["\(meta.storageId):\(meta.handle)"], queued.insert(meta.fingerprint).inserted {
                    toEnqueue.append(row)
                }
            }
        }
        if !toEnqueue.isEmpty {
            let r = enqueue(toEnqueue, mode: ObjectKeys.modeLocked)
            summary.added = r.added
            summary.skippedQueue = r.skipped
        }
        return summary
    }

    func scanLocked(forceFullScan: Bool) {
        guard case .connected(let st) = connection.currentState else {
            publishLocked(LockedScanState(error: "请先连接相机，再下载锁定内容。"))
            return
        }
        let cameraKey = st.cameraKey
        do {
            let states = Dictionary(uniqueKeysWithValues: ((try? db.lockedStates(cameraKey: cameraKey)) ?? []).map { ($0.cardKey, $0) })
            let settingsNow = settings.current
            // With "import previously locked" ON the baseline is irrelevant; otherwise every card
            // needs its baseline initialized before the cached index can be trusted as ready.
            let baselineReady = !st.cardIds.isEmpty && (
                settingsNow.importPreviouslyLocked
                    || st.cardIds.allSatisfy { states["\($0)"]?.initialized == true }
            )
            let cacheReady = baselineReady && ((try? db.countLoaded(cameraKey: cameraKey)) ?? 0) > 0

            // Fast path: baseline initialized and local index loaded. Enqueue protected rows from SQLite.
            if !forceFullScan && cacheReady {
                publishLocked(LockedScanState(scanning: true, phase: "正在核对最近锁定…"))
                // Cache may still say "unprotected" for photos freshly shot then locked in-camera.
                _ = refreshRecentProtection(cameraKey: cameraKey, enqueueNew: false)
                let r = planAndEnqueueLocked(st: st, cameraKey: cameraKey, protectedRows: (try? db.protectedObjects(cameraKey: cameraKey)) ?? [])
                let text: String
                if r.baselineRecorded > 0 && r.added == 0 {
                    text = "已记录锁定基线，本次不导入旧锁定内容。"
                } else if r.added > 0 {
                    text = "已加入队列 \(r.added) 项"
                } else if r.protectedTotal == 0 {
                    text = "相机里没有锁定内容"
                } else {
                    text = "没有新的待下载锁定内容"
                }
                publishLocked(LockedScanState(scanning: false, phase: "完成", lastResult: text, error: nil))
                log.i(TransferManager.tag, "锁定快速入队 protected=\(r.protectedTotal) enqueued=\(r.added) (未全盘扫描)")
                return
            }

            publishLocked(LockedScanState(scanning: true, phase: "正在读取存储卡句柄…"))
            var refs: [HandleRef] = []
            for card in st.cardIds {
                let handles = try scheduler.submit(priority: PtpScheduler.priorityProtection) { c in
                    try c.getObjectHandles(card, format: 0, parent: 0)
                }.wait()
                refs.append(contentsOf: handles.map { HandleRef(storageId: card, handle: $0) })
            }
            let total = refs.count
            publishLocked(LockedScanState(scanning: true, total: total, phase: "正在核对锁定状态 0/\(total)"))
            var scanned = 0
            var invalid = 0
            for ref in refs {
                do {
                    guard let updated = try refreshObjectInfoLocked(cameraKey: cameraKey, storageHint: ref.storageId, handle: ref.handle) else {
                        invalid += 1
                        scanned += 1
                        if scanned % 8 == 0 || scanned == total {
                            publishLocked(LockedScanState(scanning: true, scanned: scanned, total: total, phase: "正在核对锁定状态 \(scanned)/\(total)"))
                        }
                        continue
                    }
                    _ = updated
                } catch let e as PtpException {
                    invalid += 1
                    if e.code == Ptp.RESP_INVALID_OBJECT_HANDLE {
                        try? db.deleteHandles(cameraKey: cameraKey, storageId: ref.storageId, handles: [ref.handle])
                    }
                } catch {
                    log.w(TransferManager.tag, "锁定扫描中断：\(error.localizedDescription)")
                    if !(error is PtpException), connection.currentClient() != nil {
                        connection.recoverFromCommandFailure(error.localizedDescription)
                    }
                    publishLocked(LockedScanState(
                        scanning: false, scanned: scanned, total: total,
                        error: "扫描被连接中断打断（\(scanned)/\(total)）。相机重连后请再次点击“扫描并传输锁定内容”。"
                    ))
                    return
                }
                scanned += 1
                if scanned % 8 == 0 || scanned == total {
                    publishLocked(LockedScanState(scanning: true, scanned: scanned, total: total, phase: "正在核对锁定状态 \(scanned)/\(total)"))
                }
            }
            let r = planAndEnqueueLocked(st: st, cameraKey: cameraKey, protectedRows: (try? db.protectedObjects(cameraKey: cameraKey)) ?? [])
            settings.setLockedWatchEnabled(true)
            let text: String
            if r.baselineRecorded > 0 && r.added == 0 {
                text = "本次核对 \(scanned) 项，其中锁定 \(r.protectedTotal) 项。已把当前锁定内容记为基线，本次不导入旧锁定内容。之后新锁定且未导入的内容会自动入队。"
            } else {
                var t = "锁定扫描完成：核对 \(scanned) 项，锁定 \(r.protectedTotal) 项，新入队 \(r.added) 项"
                if r.skippedBaseline > 0 { t += "，基线内 \(r.skippedBaseline)" }
                if r.skippedImported > 0 { t += "，已导入/队列 \(r.skippedImported)" }
                if r.skippedFormat > 0 { t += "，格式不符 \(r.skippedFormat)" }
                if r.skippedQueue > 0 { t += "，入队跳过 \(r.skippedQueue)" }
                text = t + "。"
            }
            publishLocked(LockedScanState(scanning: false, scanned: scanned, total: total, phase: "完成", lastResult: text, error: nil))
            log.i(TransferManager.tag, "锁定扫描完成 scanned=\(scanned) protected=\(r.protectedTotal) enqueued=\(r.added) baselineRecorded=\(r.baselineRecorded) invalid=\(invalid)")
        } catch {
            log.e(TransferManager.tag, "锁定扫描失败", error)
            publishLocked(LockedScanState(scanning: false, error: "锁定扫描失败：\(error.localizedDescription)"))
        }
    }

    // MARK: - Event / poll watchers

    func scheduleLockedHandleCheck(handle: Int) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self = self else { return }
            self.scanLock.lock()
            let busy = self.scanningLocked
            self.scanLock.unlock()
            if busy { return }
            self.scanQueue.async { self.checkLockedHandle(handle: handle) }
        }
    }

    func checkLockedHandle(handle: Int) {
        guard case .connected(let st) = connection.currentState else { return }
        let cameraKey = st.cameraKey
        let rows = (try? db.objectsDescending(cameraKey: cameraKey))?.filter { $0.handle == handle } ?? []
        let hint = rows.first?.storageId ?? st.cardIds.first
        let wasProtected = rows.contains { $0.isProtected }
        let updated: CameraObjectRecord?
        do {
            updated = try refreshObjectInfoLocked(cameraKey: cameraKey, storageHint: hint, handle: handle)
        } catch {
            if connection.currentClient() != nil {
                connection.recoverFromCommandFailure(error.localizedDescription)
            }
            return
        }
        guard let u = updated, u.isProtected else { return }
        guard settings.current.lockedWatchEnabled else { return }
        let cardKey = "\(u.storageId)"
        let stateRow = try? db.lockedState(cameraKey: cameraKey, cardKey: cardKey)
        let importOld = settings.current.importPreviouslyLocked
        if !importOld && stateRow?.initialized != true {
            // Switch OFF but no baseline yet: baseline must cover every currently protected item,
            // so trigger a full verification scan instead of recording just one fingerprint.
            log.i(TransferManager.tag, "锁定监听收到保护事件但尚未建立基线，转为完整锁定扫描")
            startLockedScan(forceFullScan: true)
            return
        }
        if !wasProtected || rows.isEmpty {
            processProtectedLocked(cameraKey: cameraKey, updated: u)
        }
    }

    func refreshWatchedTargets(cameraKey: String) {
        let now = nowMs()
        watchLock.lock()
        var live: [WatchTarget] = []
        for (target, addedAt) in watchTargets {
            if target.cameraKey != cameraKey { continue }
            if now - addedAt > TransferManager.watchTTLMs {
                watchTargets.removeValue(forKey: target)
            } else {
                live.append(target)
            }
        }
        var cursor = watchRotateCursor
        watchLock.unlock()
        guard !live.isEmpty else { return }
        let batch = min(TransferManager.watchBatch, live.count)
        if cursor >= live.count { cursor = 0 }
        for i in 0..<batch {
            let target = live[(cursor + i) % live.count]
            guard let row = try? db.findObject(cameraKey: target.cameraKey, storageId: target.storageId, handle: target.handle) else {
                watchLock.lock(); watchTargets.removeValue(forKey: target); watchLock.unlock()
                continue
            }
            let wasProtected = row.isProtected
            let updated: CameraObjectRecord?
            do {
                updated = try refreshObjectInfoLocked(cameraKey: cameraKey, storageHint: target.storageId, handle: target.handle)
            } catch {
                log.w(TransferManager.tag, "刷新新对象锁定状态中断：\(error.localizedDescription)")
                break
            }
            guard let u = updated else { continue }
            if u.isProtected && !wasProtected && settings.current.lockedWatchEnabled {
                processProtectedLocked(cameraKey: cameraKey, updated: u)
            }
        }
        watchLock.lock()
        watchRotateCursor = (cursor + batch) % live.count
        watchLock.unlock()
    }

    func refreshObjectInfoLocked(cameraKey: String, storageHint: Int64?, handle: Int) throws -> CameraObjectRecord? {
        let info: PtpObjectInfo
        do {
            info = try scheduler.submit(priority: PtpScheduler.priorityProtection) { c in try c.getObjectInfo(handle) }.wait()
        } catch let e as PtpException {
            if e.code == Ptp.RESP_INVALID_OBJECT_HANDLE, let hint = storageHint {
                try? db.deleteHandles(cameraKey: cameraKey, storageId: hint, handles: [handle])
            }
            return nil
        }
        let storageId: Int64
        if info.storageId != 0 {
            storageId = info.storageId
        } else if let hint = storageHint {
            storageId = hint
        } else {
            return nil
        }
        let ext = MediaKinds.extensionOf(info.filename, info.format)
        let kind = MediaKinds.kindOf(ext, info.format)
        let fp = LogicalFingerprint.of(filename: info.filename, size: info.compressedSize)
        let now = nowMs()
        try? db.insertSkeletons(cameraKey: cameraKey, storageId: storageId, handles: [handle], now: now)
        let record = CameraObjectRecord(
            cameraKey: cameraKey, storageId: storageId, handle: handle, filename: info.filename, ext: ext,
            format: info.format, kind: kind.rawValue, size: info.compressedSize,
            width: Int(info.imagePixWidth), height: Int(info.imagePixHeight), protection: info.protectionStatus,
            captureTimeMs: PtpDatasets.parseCaptureTimeMs(info.captureDate), captureDate: info.captureDate,
            thumbSize: info.thumbCompressedSize, infoLoaded: true, fingerprint: fp, imported: false,
            importedSha256: nil, updatedAt: now
        )
        try? db.updateObjectInfo(record)
        return try? db.findObject(cameraKey: cameraKey, storageId: storageId, handle: handle)
    }

    /// Refresh protection for the newest cached rows that are still marked unprotected (bounded).
    @discardableResult
    func refreshRecentProtection(cameraKey: String, enqueueNew: Bool, limit: Int = TransferManager.recentRecheckLimit) -> Int {
        let candidates = ((try? db.objectsDescending(cameraKey: cameraKey)) ?? [])
            .filter { !$0.isProtected }
            .prefix(limit)
        var changed = 0
        for row in candidates {
            let updated: CameraObjectRecord?
            do {
                updated = try refreshObjectInfoLocked(cameraKey: cameraKey, storageHint: row.storageId, handle: row.handle)
            } catch {
                log.w(TransferManager.tag, "核对最近锁定状态中断：\(error.localizedDescription)")
                break
            }
            guard let u = updated else { continue }
            if u.isProtected && !row.isProtected {
                changed += 1
                if enqueueNew { processProtectedLocked(cameraKey: cameraKey, updated: u) }
            }
        }
        return changed
    }

    func processProtectedLocked(cameraKey: String, updated: CameraObjectRecord) {
        guard updated.isProtected else { return }
        let cardKey = "\(updated.storageId)"
        let stateRow = try? db.lockedState(cameraKey: cameraKey, cardKey: cardKey)
        let importOld = settings.current.importPreviouslyLocked
        if !importOld && stateRow?.initialized != true {
            // No baseline yet: never record a single object as the whole baseline.
            log.i(TransferManager.tag, "锁定监听发现保护对象但尚未建立基线，等待完整核对：\(updated.filename)")
            return
        }
        let baseline = Set((try? db.baselineFingerprints(cameraKey: cameraKey, cardKey: cardKey)) ?? [])
        let imported = (try? db.ledgerFingerprints(cameraKey: cameraKey)) ?? []
        let queued = (try? db.activeOrDoneFingerprints(cameraKey: cameraKey)) ?? []
        let plan = LockedPlanner.plan(
            protectedObjects: [updated.toMeta()],
            existingBaseline: baseline,
            baselineInitialized: stateRow?.initialized == true,
            importPreviouslyLocked: importOld,
            importedFingerprints: imported,
            format: settings.current.transferFormat,
            includeVideos: lockedIncludeVideos,
            alreadyQueuedFingerprints: queued
        )
        if !plan.baselineToRecord.isEmpty {
            let now = nowMs()
            try? db.insertBaseline(cameraKey: cameraKey, cardKey: cardKey, fingerprints: plan.baselineToRecord, now: now)
            try? db.putLockedState(LockedCardStateRecord(cameraKey: cameraKey, cardKey: cardKey, initialized: true, updatedAt: now))
        }
        if !plan.toTransfer.isEmpty {
            let r = enqueue([updated], mode: ObjectKeys.modeLocked)
            if r.added > 0 {
                log.i(TransferManager.tag, "锁定事件：\(updated.filename) 新增锁定，已入队")
                var s = currentLockedState
                s.lastResult = "发现新锁定内容：\(updated.filename)，已加入传输队列。"
                publishLocked(s)
            }
        }
    }

    /// Cheap incremental refresh used while the Locked page is open / watch is on.
    func pollLockedChanges() {
        guard case .connected(let st) = connection.currentState else { return }
        let cameraKey = st.cameraKey

        // 1) New / removed handles on each card (cheap: one GetObjectHandles per card).
        if lockedPageVisible || settings.current.lockedWatchEnabled {
            for card in st.cardIds {
                let handles: [Int]
                do {
                    handles = try scheduler.submit(priority: PtpScheduler.priorityProtection) { c in
                        try c.getObjectHandles(card, format: 0, parent: 0)
                    }.wait()
                } catch {
                    continue
                }
                let known = Set((try? db.objectHandles(cameraKey: cameraKey, storageId: card)) ?? [])
                let present = Set(handles)
                let removed = known.filter { !present.contains($0) }
                if !removed.isEmpty {
                    try? db.deleteHandles(cameraKey: cameraKey, storageId: card, handles: Array(removed))
                }
                let fresh = present.filter { !known.contains($0) }.sorted()
                for handle in fresh {
                    guard let u = try? refreshObjectInfoLocked(cameraKey: cameraKey, storageHint: card, handle: handle) else { continue }
                    watchNewObject(u)
                    if u.isProtected && settings.current.lockedWatchEnabled {
                        processProtectedLocked(cameraKey: cameraKey, updated: u)
                    }
                }
            }
        }

        // 2) Newly introduced objects: only these are refreshed automatically, regardless of page.
        refreshWatchedTargets(cameraKey: cameraKey)

        // 3) While the page is visible, also re-check a small rotating slice of existing rows so
        //    locking an older photo in camera playback is picked up without a full scan.
        guard lockedPageVisible else { return }
        let all = (try? db.objectsDescending(cameraKey: cameraKey)) ?? []
        if all.isEmpty { return }
        let batch = min(12, all.count)
        for i in 0..<batch {
            let idx = (lockedRotateCursor + i) % all.count
            let row = all[idx]
            let wasProtected = row.isProtected
            let updated: CameraObjectRecord?
            do {
                updated = try refreshObjectInfoLocked(cameraKey: cameraKey, storageHint: row.storageId, handle: row.handle)
            } catch {
                // Link-level failure: next loop will retry after recovery.
                return
            }
            guard let u = updated else { continue }
            if u.isProtected && !wasProtected && settings.current.lockedWatchEnabled {
                processProtectedLocked(cameraKey: cameraKey, updated: u)
            }
        }
        lockedRotateCursor = (lockedRotateCursor + batch) % all.count
    }
}