import SwiftUI
import UIKit
import AVKit
import PTPCore
import AppCore

// MARK: - Locked screen (M5, port of ui/LockedScreen.kt)

struct LockedScreen: View {
    @EnvironmentObject var model: AppModel
    @State private var previewTarget: PreviewTarget?
    @State private var showSettings = false
    @State private var activeAlert: ActiveAlert?

    struct PreviewTarget: Identifiable {
        let key: String
        var id: String { key }
    }

    struct LockedInfo: Identifiable {
        let id = UUID()
        let title: String
        let text: String
    }

    enum ActiveAlert: Identifiable {
        case reset
        case info(LockedInfo)

        var id: String {
            switch self {
            case .reset: return "reset"
            case .info(let i): return i.id.uuidString
            }
        }
    }

    private var connected: Bool {
        if case .connected = model.connectionState { return true }
        return false
    }

    private var locked: LockedScanState { model.lockedState }
    private var runtime: TransferRuntimeState { model.transferRuntime }
    private var summary: TransferSummary { model.transferSummary }

    private var sortedProtected: [CameraObjectRecord] {
        model.protectedObjects.sorted { a, b in
            let ta = a.captureTimeMs ?? 0
            let tb = b.captureTimeMs ?? 0
            if ta != tb { return ta > tb }
            return a.handle > b.handle
        }
    }

    private var failedLocked: [TransferTaskRecord] {
        model.transferTasks.filter { $0.mode == ObjectKeys.modeLocked && $0.status == TaskStatus.failed }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ConnectionSummaryBar()
                Text("锁定内容")
                    .font(.system(size: 22, weight: .bold))
                    .padding(.top, 2)
                summaryCard
                settingsCard
                if model.protectedObjects.isEmpty {
                    emptyState
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(sortedProtected, id: \.key) { obj in
                            LockedRow(obj: obj, connected: connected, onPreview: { previewTarget = PreviewTarget(key: obj.key) })
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 110)
        }
        .background(Color(.systemGroupedBackground))
        .onAppear { model.setLockedPageVisible(true) }
        .onDisappear { model.setLockedPageVisible(false) }
        .fullScreenCover(item: $previewTarget) { target in
            PhotoPreviewOverlay(
                objects: sortedProtected,
                startKey: target.key,
                deleteAfter: model.settings.deleteAfterLocked,
                lockedMode: true,
                selection: .constant([]),
                onClose: { previewTarget = nil }
            )
            .environmentObject(model)
        }
        .alert(item: $activeAlert) { item in
            switch item {
            case .reset:
                return Alert(
                    title: Text("重置基线？"),
                    message: Text("重置不会立刻下载或删除任何内容，已导入记录会保留。\n\n重置后，下次扫描会把相机里当前锁定的内容重新记为“不导入”；之后只有新锁定的内容才会自动传输。\n\n如果你想把以前锁定的旧照片或视频也传回来，不要重置，请打开“导入旧锁定”，再点“刷新锁定”查看状态并下载。"),
                    primaryButton: .destructive(Text("确认重置")) { model.resetLockedBaseline() },
                    secondaryButton: .cancel(Text("取消"))
                )
            case .info(let i):
                return Alert(title: Text(i.title), message: Text(i.text), dismissButton: .default(Text("知道了")))
            }
        }
    }

    // MARK: Summary card

    private var photoCount: Int { model.protectedObjects.filter { !$0.isVideo }.count }
    private var videoCount: Int { model.protectedObjects.filter { $0.isVideo }.count }
    private var importedCount: Int { model.protectedObjects.filter { $0.imported }.count }
    private var pendingCount: Int { model.protectedObjects.filter { !$0.imported }.count }

    private var summaryCard: some View {
        CardBox {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        Circle()
                            .stroke(Color.orange.opacity(0.18), lineWidth: 1)
                            .frame(width: 48, height: 48)
                        Circle()
                            .fill(Color.orange.opacity(0.16))
                            .frame(width: 38, height: 38)
                        Image(systemName: "lock.fill")
                            .font(.system(size: 16))
                            .foregroundColor(.orange)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("锁定 \(model.protectedObjects.count) 项")
                            .font(.system(size: 17, weight: .bold))
                        Text("照片 \(photoCount) · 视频 \(videoCount) · 待处理 \(pendingCount) · 已导入 \(importedCount)")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    infoButton("下载", "下载相机里所有锁定的照片和视频。\n\n首次使用会先完整核对一次相机并建立基线；之后直接读取本地缓存快速入队。")
                }

                if summary.pending > 0 || runtime.running || runtime.waitingForCamera || runtime.paused {
                    Text(queueLine)
                        .font(.system(size: 11))
                        .foregroundColor(.orange)
                        .padding(.top, 8)
                }

                Button {
                    model.startLockedScan()
                } label: {
                    HStack(spacing: 6) {
                        if locked.scanning {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: "arrow.down.circle")
                        }
                        Text(locked.scanning ? "处理中" : "下载锁定内容")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundColor(connected && !locked.scanning ? .black : .secondary)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(connected && !locked.scanning ? AnyShapeStyle(LinearGradient(
                                colors: [Color.orange, Color(red: 1.0, green: 0.62, blue: 0.0)],
                                startPoint: .topLeading, endPoint: .bottomTrailing)) : AnyShapeStyle(Color(.tertiarySystemGroupedBackground)))
                    )
                }
                .buttonStyle(.plain)
                .disabled(!connected || locked.scanning)
                .padding(.top, 14)

                HStack(spacing: 4) {
                    Button {
                        model.refreshLockedStatus()
                    } label: {
                        Text(locked.scanning ? "处理中" : "刷新锁定")
                            .font(.system(size: 12))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .overlay(Capsule().stroke(Color(.separator), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(!connected || locked.scanning)
                    .opacity(connected && !locked.scanning ? 1 : 0.5)
                    infoButton("刷新锁定", "重新读取相机里所有照片和视频的锁定状态，只更新状态，不会自动下载。\n\n用于 App 未运行时，你在相机上补锁或取消了旧照片的锁定。")
                    Spacer(minLength: 4)
                    if !failedLocked.isEmpty {
                        Button {
                            failedLocked.forEach { model.retryTask($0.id) }
                        } label: {
                            Text("重试 (\(failedLocked.count))")
                                .font(.system(size: 12))
                                .foregroundColor(.red)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .overlay(Capsule().stroke(Color(.separator), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 8)

                if locked.scanning {
                    VStack(alignment: .leading, spacing: 6) {
                        if locked.total > 0 && locked.scanned > 0 {
                            ProgressView(value: min(1.0, max(0.0, Double(locked.scanned) / Double(locked.total))))
                                .progressViewStyle(.linear)
                                .tint(.orange)
                        } else {
                            ProgressView()
                                .progressViewStyle(.linear)
                                .tint(.orange)
                        }
                        Text(scanLine)
                            .font(.system(size: 12))
                            .foregroundColor(.orange)
                    }
                    .padding(.top, 10)
                }
                if !locked.lastResult.isEmpty {
                    Text(locked.lastResult)
                        .font(.system(size: 12))
                        .foregroundColor(.green)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                }
                if let err = locked.error, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                }
            }
            .padding(16)
        }
    }

    private var queueLine: String {
        if runtime.paused { return "队列已暂停（队列剩 \(summary.pending) 项）" }
        if runtime.waitingForCamera { return "队列剩 \(summary.pending) 项，等待相机重连后续传" }
        if runtime.running {
            let name = runtime.activeName.isEmpty ? "…" : runtime.activeName
            return "正在传输：\(name) \(Int(runtime.activeProgress * 100))%（剩 \(summary.pending) 项）"
        }
        return "队列剩 \(summary.pending) 项"
    }

    private var scanLine: String {
        var s = locked.phase.isEmpty ? "正在检查相机锁定标记…" : locked.phase
        if locked.total > 0 { s += "（\(locked.scanned)/\(locked.total)）" }
        return s
    }

    // MARK: Collapsible settings

    private var settingsCard: some View {
        CardBox(padding: 14) {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { showSettings.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text("锁定设置")
                            .font(.system(size: 15, weight: .semibold))
                        Spacer()
                        if !showSettings {
                            Text("监听\(model.settings.lockedWatchEnabled ? "开" : "关") · 传完删除\(model.settings.deleteAfterLocked ? "开" : "关")")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Image(systemName: showSettings ? "chevron.up" : "chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showSettings {
                    VStack(alignment: .leading, spacing: 8) {
                        settingRow(
                            title: "导入旧锁定",
                            isOn: model.settings.importPreviouslyLocked,
                            onChange: { model.setImportPreviouslyLocked($0) },
                            info: ("导入旧锁定", "开启：之前已经锁定的照片和视频也会下载。\n关闭：只传之后新锁定的内容，开启时相机里已有的锁定内容记为不导入。")
                        )
                        settingRow(
                            title: "增量监听",
                            isOn: model.settings.lockedWatchEnabled,
                            onChange: { model.setLockedWatchEnabled($0) },
                            info: ("增量监听", "保持连接时自动发现新锁定的照片和视频并入队；重连后自动补扫。")
                        )
                        HStack(spacing: 8) {
                            Button { model.setDeleteAfterLocked(!model.settings.deleteAfterLocked) } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: model.settings.deleteAfterLocked ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 13))
                                    Text("传完删原片")
                                        .font(.system(size: 12))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .foregroundColor(model.settings.deleteAfterLocked ? .orange : .secondary)
                                .background(
                                    Capsule().fill(model.settings.deleteAfterLocked ? Color.orange.opacity(0.14) : Color(.tertiarySystemGroupedBackground))
                                )
                                .overlay(
                                    Capsule().stroke(model.settings.deleteAfterLocked ? Color.orange.opacity(0.55) : Color(.separator), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            infoButton("传完删原片", "开启后，锁定内容里的照片和视频传输并校验成功后会从相机存储卡中删除。\n\n删除后无法恢复，只影响之后新加入队列的任务。")
                            Spacer()
                        }
                        .padding(.top, 2)

                        HStack(spacing: 4) {
                            Spacer()
                            Button {
                                activeAlert = .reset
                            } label: {
                                Text("重置基线")
                                    .font(.system(size: 12))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(.separator), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .disabled(locked.scanning)
                            .opacity(locked.scanning ? 0.5 : 1)
                            infoButton("重置基线", "把当前锁定内容记为不导入，不下载也不删除；之后只有新锁定的内容会自动传输。\n\n已导入记录会保留。软件关闭期间在相机上新锁定的旧照片不受影响，可用“刷新锁定”查看。")
                        }
                    }
                    .padding(.top, 10)
                }
            }
        }
    }

    private func settingRow(title: String, isOn: Bool, onChange: @escaping (Bool) -> Void, info: (String, String)) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
            infoButton(info.0, info.1)
            Spacer()
            Toggle("", isOn: Binding(get: { isOn }, set: { onChange($0) }))
                .labelsHidden()
                .tint(.orange)
        }
    }

    private func infoButton(_ title: String, _ text: String) -> some View {
        Button {
            activeAlert = .info(LockedInfo(title: title, text: text))
        } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 14))
                .foregroundColor(.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)说明")
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "lock")
                .font(.system(size: 34))
                .foregroundColor(.orange)
            Text("还没有发现锁定内容")
                .font(.system(size: 16, weight: .semibold))
            Text("连接相机后点“下载”。")
                .font(.system(size: 13))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(12)
    }
}

// MARK: - Card container

private struct CardBox<Content: View>: View {
    let padding: CGFloat
    let content: () -> Content

    init(padding: CGFloat = 0, @ViewBuilder content: @escaping () -> Content) {
        self.padding = padding
        self.content = content
    }

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(Color(.secondarySystemGroupedBackground))
            .cornerRadius(12)
    }
}

// MARK: - Protected row

private struct LockedRow: View {
    @EnvironmentObject var model: AppModel
    let obj: CameraObjectRecord
    let connected: Bool
    let onPreview: () -> Void

    @State private var image: UIImage?
    @State private var durationMs: Int64 = -1
    @State private var playItem: PlayItem?

    struct PlayItem: Identifiable {
        let url: URL
        var id: String { url.absoluteString }
    }

    private var activeTask: TransferTaskRecord? {
        model.transferTasks.first {
            $0.cameraKey == obj.cameraKey && $0.storageId == obj.storageId
                && $0.handle == obj.handle && $0.totalBytes == obj.size
        }
    }

    private var importedOrDone: Bool {
        obj.imported || activeTask?.status == TaskStatus.completed
    }

    private var metaLine: String {
        var parts: [String] = [obj.ext.uppercased(), formatBytes(obj.size)]
        let dur = formatDuration(durationMs)
        if !dur.isEmpty { parts.append(dur) }
        if let t = obj.captureTimeMs, t > 0 {
            parts.append(String(formatDateTime(t).prefix(10)))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Button(action: onPreview) {
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color(.tertiarySystemGroupedBackground))
                        .frame(width: 56, height: 56)
                    if let img = image {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else {
                        Image(systemName: obj.isVideo ? "video" : "photo")
                            .font(.system(size: 18))
                            .foregroundColor(.secondary)
                            .frame(width: 56, height: 56)
                    }
                    if obj.isVideo {
                        Text("视频")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(Color(red: 0.5, green: 0.82, blue: 1.0))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.black.opacity(0.55))
                            .cornerRadius(3)
                            .padding(3)
                    }
                }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                Text(displayName)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(metaLine)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                statusLine
            }

            Spacer(minLength: 4)

            trailingAction
        }
        .padding(10)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(12)
        .contentShape(Rectangle())
        .onTapGesture { onPreview() }
        .task(id: "\(obj.key)|\(obj.fingerprint)|\(connected)") { await loadSmall() }
        .task(id: "\(obj.key)|\(obj.imported)|\(activeTask?.status ?? "")") { await loadDuration() }
        .sheet(item: $playItem) { item in
            NavigationStack {
                VideoPlayer(player: AVPlayer(url: item.url))
                    .ignoresSafeArea()
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { playItem = nil }
                        }
                    }
            }
        }
    }

    private var displayName: String {
        if !obj.filename.isEmpty { return obj.filename }
        return obj.isVideo ? "视频 #\(obj.handle)" : "照片 #\(obj.handle)"
    }

    @ViewBuilder private var statusLine: some View {
        if obj.imported {
            HStack(spacing: 3) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 11))
                    .foregroundColor(activeTask?.deleteError != nil ? .red : .green)
                Text(deleteNote)
                    .font(.system(size: 11))
                    .foregroundColor(activeTask?.deleteError != nil ? .red : .green)
                    .lineLimit(2)
            }
        } else if let task = activeTask, task.isTerminal, task.status == TaskStatus.completed {
            Text("已完成")
                .font(.system(size: 11))
                .foregroundColor(.green)
        } else if let task = activeTask {
            Text("\(statusLabel(task.status)) · \(Int(task.progress * 100))%")
                .font(.system(size: 11))
                .foregroundColor(task.status == TaskStatus.failed ? .red : .orange)
        } else {
            Text("未导入")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
    }

    private var deleteNote: String {
        if activeTask?.deleteDone == true { return "已导入并删除相机原片" }
        if let err = activeTask?.deleteError { return "已导入；删除相机原片失败：\(err)" }
        if activeTask?.deleteAfterTransfer == true { return "已导入；等待删除相机原片" }
        return "已导入"
    }

    @ViewBuilder private var trailingAction: some View {
        if obj.isVideo && importedOrDone {
            Button {
                if let url = model.mediaURL(for: obj) { playItem = PlayItem(url: url) }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "play.fill").font(.system(size: 11))
                    Text("播放").font(.system(size: 12))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .overlay(Capsule().stroke(Color(.separator), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(model.mediaURL(for: obj) == nil)
            .opacity(model.mediaURL(for: obj) == nil ? 0.45 : 1)
        } else if obj.imported {
            EmptyView()
        } else if let task = activeTask, task.status == TaskStatus.failed {
            Button {
                model.retryTask(task.id)
            } label: {
                Text("重试")
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .overlay(Capsule().stroke(Color(.separator), lineWidth: 1))
            }
            .buttonStyle(.plain)
        } else if activeTask != nil {
            EmptyView()
        } else {
            Button {
                model.enqueueLocked([obj])
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.down.circle").font(.system(size: 12))
                    Text("下载").font(.system(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundColor(connected && obj.infoLoaded ? .black : .secondary)
                .background(
                    Capsule().fill(connected && obj.infoLoaded ? Color.orange : Color(.tertiarySystemGroupedBackground))
                )
            }
            .buttonStyle(.plain)
            .disabled(!connected || !obj.infoLoaded)
        }
    }

    // MARK: Data loading

    private func loadSmall() async {
        if let cached = ThumbImageCache.shared.get("small:" + obj.key) {
            if image !== cached { image = cached }
            return
        }
        let thumbs = model.thumbs
        let isConnected = connected
        let img: UIImage? = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                var url: URL? = thumbs.cachedSmall(obj)
                if url == nil && isConnected { url = thumbs.smallFile(obj) }
                if url == nil { url = thumbs.cachedSmall(obj) }
                if let u = url, let data = try? Data(contentsOf: u), let decoded = UIImage(data: data) {
                    cont.resume(returning: decoded)
                } else {
                    cont.resume(returning: nil)
                }
            }
        }
        if let img = img {
            ThumbImageCache.shared.put("small:" + obj.key, img)
            if !Task.isCancelled { image = img }
        }
    }

    private func loadDuration() async {
        guard obj.isVideo, importedOrDone, durationMs <= 0 else { return }
        guard let url = model.mediaURL(for: obj) else { return }
        if let secs = await readVideoDurationSeconds(url) {
            durationMs = Int64(secs * 1000)
        }
    }
}