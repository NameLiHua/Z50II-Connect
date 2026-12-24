import SwiftUI
import UIKit
import AVKit
import PTPCore
import AppCore

// MARK: - Filters

enum BrowseFilter: String, CaseIterable, Identifiable {
    case all, raw, jpeg, video, imported, unimported, locked, unlocked
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: return "全部"
        case .raw: return "RAW"
        case .jpeg: return "JPEG"
        case .video: return "视频"
        case .imported: return "已导入"
        case .unimported: return "未导入"
        case .locked: return "已锁定"
        case .unlocked: return "未锁定"
        }
    }
}

// MARK: - Shared image cache & helpers

/// In-memory decoded image cache (analogous to Coil's memory cache on Android).
final class ThumbImageCache {
    static let shared = ThumbImageCache()
    private let cache = NSCache<NSString, UIImage>()
    private init() { cache.countLimit = 400 }
    func get(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    func put(_ key: String, _ image: UIImage) { cache.setObject(image, forKey: key as NSString) }
    func clear() { cache.removeAllObjects() }
}

func formatBytes(_ bytes: Int64) -> String {
    if bytes <= 0 { return "0 B" }
    let units = ["B", "KB", "MB", "GB", "TB"]
    var v = Double(bytes)
    var i = 0
    while v >= 1024 && i < units.count - 1 {
        v /= 1024
        i += 1
    }
    return i == 0 ? "\(Int(v)) B" : String(format: "%.1f %@", v, units[i])
}

func formatDuration(_ ms: Int64) -> String {
    guard ms > 0 else { return "" }
    let total = Int(ms / 1000)
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

func formatDateTime(_ ms: Int64?) -> String {
    guard let ms = ms, ms > 0 else { return "—" }
    let df = DateFormatter()
    df.locale = Locale(identifier: "en_US_POSIX")
    df.dateFormat = "yyyy-MM-dd HH:mm"
    return df.string(from: Date(timeIntervalSince1970: Double(ms) / 1000.0))
}

func statusLabel(_ status: String) -> String {
    switch status {
    case "QUEUED": return "排队中"
    case "PARTIAL": return "续传中"
    case "WAITING_RETRY": return "等待重试"
    case "VERIFYING": return "校验中"
    case "FAILED": return "失败"
    case "COMPLETED": return "已完成"
    case "CANCELLED": return "已取消"
    case "IN_PROGRESS": return "传输中"
    default: return status
    }
}

private func dayLabel(_ ms: Int64) -> String {
    if ms <= 0 { return "未知日期" }
    let date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
    let cal = Calendar.current
    if cal.isDateInToday(date) { return "今天" }
    if cal.isDateInYesterday(date) { return "昨天" }
    let df = DateFormatter()
    df.locale = Locale(identifier: "en_US_POSIX")
    df.dateFormat = "yyyy-MM-dd"
    return df.string(from: date)
}

// MARK: - Library screen

struct LibraryScreen: View {
    @EnvironmentObject var model: AppModel
    @State private var filters: Set<BrowseFilter> = [.all]
    @State private var selection: Set<String> = []
    @State private var previewTarget: PreviewTarget?
    @State private var showDeleteInfo = false
    @State private var scrolledDown = false
    @State private var scrollResetToken = 0

    struct PreviewTarget: Identifiable {
        let key: String
        var id: String { key }
    }

    private var connected: Bool {
        if case .connected = model.connectionState { return true }
        return false
    }

    private var connectedInfo: ConnectedInfo? {
        if case .connected(let info) = model.connectionState { return info }
        return nil
    }

    private var visible: [CameraObjectRecord] {
        let active = filters
        return model.objects.filter { match($0, active) }.sorted { a, b in
            let ta = a.captureTimeMs ?? 0
            let tb = b.captureTimeMs ?? 0
            if ta != tb { return ta > tb }
            return a.handle > b.handle
        }
    }

    private func match(_ obj: CameraObjectRecord, _ active: Set<BrowseFilter>) -> Bool {
        if active == [.all] { return obj.kindEnum != .other }
        let raw = active.contains(.raw)
        let jpeg = active.contains(.jpeg)
        let video = active.contains(.video)
        let typeRestricted = raw || jpeg || video
        let ext = obj.ext
        let typeOk = !typeRestricted
            || (raw && MediaKinds.isRaw(ext))
            || (jpeg && (MediaKinds.isJpeg(ext) || MediaKinds.isHeif(ext) || ext.uppercased() == "TIF" || ext.uppercased() == "TIFF"))
            || (video && obj.isVideo)
        let importOk: Bool
        if active.contains(.imported) && active.contains(.unimported) {
            importOk = true
        } else if active.contains(.imported) {
            importOk = obj.imported
        } else if active.contains(.unimported) {
            importOk = !obj.imported
        } else {
            importOk = true
        }
        let lockOk: Bool
        if active.contains(.locked) && active.contains(.unlocked) {
            lockOk = true
        } else if active.contains(.locked) {
            lockOk = obj.isProtected
        } else if active.contains(.unlocked) {
            lockOk = !obj.isProtected
        } else {
            lockOk = true
        }
        return typeOk && importOk && lockOk
    }

    private var groupedByDay: [(day: String, items: [CameraObjectRecord])] {
        var order: [String] = []
        var map: [String: [CameraObjectRecord]] = [:]
        for obj in visible {
            let d = dayLabel(obj.captureTimeMs ?? 0)
            if map[d] == nil {
                order.append(d)
                map[d] = []
            }
            map[d]!.append(obj)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    private var photoCount: Int {
        model.objects.filter { !$0.isVideo && $0.kindEnum != .other }.count
    }

    private var videoCount: Int {
        model.objects.filter { $0.isVideo }.count
    }

    private var selectionMode: Bool { !selection.isEmpty }

    private var selectedObjects: [CameraObjectRecord] {
        model.objects.filter { selection.contains($0.key) }
    }

    private func toggleFilter(_ f: BrowseFilter) {
        if f == .all {
            filters = [.all]
        } else {
            var next = filters.subtracting([.all])
            if next.contains(f) { next.remove(f) } else { next.insert(f) }
            filters = next.isEmpty ? [.all] : next
        }
        selection = []
        previewTarget = nil
        scrollResetToken += 1
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            content
            if selectionMode { selectionBar }
        }
        .background(Color(.systemBackground))
        .fullScreenCover(item: $previewTarget) { target in
            PhotoPreviewOverlay(
                objects: visible,
                startKey: target.key,
                deleteAfter: model.settings.deleteAfterBrowse,
                selection: $selection,
                onToggleSelection: { obj in toggleSelection(obj) },
                onClose: { previewTarget = nil }
            )
            .environmentObject(model)
        }
    }

    // MARK: Header

    @ViewBuilder private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            if selectionMode {
                HStack(spacing: 4) {
                    Button { selection = [] } label: {
                        Image(systemName: "xmark").foregroundColor(.orange)
                    }
                    .frame(width: 40, height: 40)
                    Text("已选 \(selection.count) 项")
                        .font(.system(size: 18, weight: .bold))
                    Spacer()
                    Button("取消") { selection = [] }
                        .font(.system(size: 14))
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)
            } else {
                HStack(alignment: .center, spacing: 2) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("相机相册")
                            .font(.system(size: 22, weight: .bold))
                        HStack(spacing: 6) {
                            Circle()
                                .fill(connected ? Color.green : Color.orange)
                                .frame(width: 7, height: 7)
                            Text(connectionSubtitle)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    Button { model.setDarkTheme(!model.settings.darkTheme) } label: {
                        Image(systemName: model.settings.darkTheme ? "sun.max" : "moon")
                            .foregroundColor(.secondary)
                    }
                    .frame(width: 36, height: 40)
                    .accessibilityLabel(model.settings.darkTheme ? "切换到白色主题" : "切换到深色主题")
                    Button { model.refreshIndex() } label: {
                        Image(systemName: "arrow.clockwise")
                            .foregroundColor(connected ? .orange : .secondary)
                    }
                    .frame(width: 36, height: 40)
                    .disabled(!connected)
                    .accessibilityLabel("刷新索引")
                    Menu {
                        Button("刷新索引") { model.refreshIndex() }
                        Button("断开相机", role: .destructive) { model.disconnect() }
                            .disabled(!connected)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundColor(.secondary)
                            .frame(width: 36, height: 40)
                    }
                    .accessibilityLabel("更多")
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }

            // Compact stats
            HStack {
                Text("共 \(model.objects.count) 项（照片 \(photoCount) · 视频 \(videoCount)）· 已导入 \(model.counts.imported)")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                Spacer()
                Text("当前 \(visible.count) 项")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)

            // Sync strip
            if model.indexState.syncing {
                syncStrip
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
            }

            // Filter chips
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(BrowseFilter.allCases) { f in
                        filterChip(f)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }

            // Delete-after chip + info
            HStack(spacing: 8) {
                Button { model.setDeleteAfterBrowse(!model.settings.deleteAfterBrowse) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: model.settings.deleteAfterBrowse ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 13))
                        Text("传完删原片")
                            .font(.system(size: 12))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .foregroundColor(deleteChipColor)
                    .background(
                        Capsule().fill(model.settings.deleteAfterBrowse ? Color.orange.opacity(0.14) : Color(.secondarySystemGroupedBackground))
                    )
                    .overlay(
                        Capsule().stroke(model.settings.deleteAfterBrowse ? Color.orange.opacity(0.55) : Color(.separator), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .disabled(!connected)
                .opacity(connected ? 1 : 0.5)

                Button { showDeleteInfo = true } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 14))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("传完删原片说明")
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 4)
        }
        .alert("传完删原片", isPresented: $showDeleteInfo) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("开启后，每个传输成功的照片或视频会从相机存储卡中删除。\n\n只影响之后新加入队列的任务，删除前会逐个校验文件完整性，删除后无法恢复。")
        }
    }

    private var deleteChipColor: Color {
        if !connected { return .secondary }
        return model.settings.deleteAfterBrowse ? .orange : .secondary
    }

    private var connectionSubtitle: String {
        if let info = connectedInfo {
            let topo = info.topology == "AP" ? "相机 Wi-Fi" : "手机热点"
            return "\(info.cameraName) · \(info.host) · \(topo)"
        }
        if case .reconnecting = model.connectionState { return "重连中…" }
        return "未连接"
    }

    private var syncStrip: some View {
        let idx = model.indexState
        let text: String
        let progress: Double?
        if idx.cardsTotal > 0 && idx.cardsDone < idx.cardsTotal {
            text = "正在读取存储卡列表…（\(idx.cardsDone)/\(idx.cardsTotal)）"
            progress = Double(idx.cardsDone) / Double(max(1, idx.cardsTotal))
        } else if idx.totalToLoad > 0 {
            text = "正在读取照片信息 \(idx.loadedCount)/\(idx.totalToLoad)，缩略图会边看边加载"
            progress = min(1.0, max(0.0, Double(idx.loadedCount) / Double(idx.totalToLoad)))
        } else {
            text = idx.lastMessage.isEmpty ? "正在同步相机照片索引…" : idx.lastMessage
            progress = nil
        }
        return VStack(alignment: .leading, spacing: 5) {
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.orange)
            if let p = progress, p > 0 {
                ProgressView(value: p)
                    .progressViewStyle(.linear)
                    .tint(.orange)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(.orange)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(10)
    }

    private func filterChip(_ f: BrowseFilter) -> some View {
        let selected = filters.contains(f)
        return Button { toggleFilter(f) } label: {
            Text(f.label)
                .font(.system(size: 12, weight: selected ? .bold : .regular))
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .foregroundColor(selected ? .orange : .secondary)
                .background(Capsule().fill(selected ? Color.orange.opacity(0.14) : Color(.secondarySystemGroupedBackground)))
                .overlay(Capsule().stroke(selected ? Color.orange.opacity(0.55) : Color(.separator), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if visible.isEmpty {
            VStack(spacing: 10) {
                if model.indexState.syncing {
                    ProgressView().tint(.orange)
                    Text("正在读取照片列表…")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                } else {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 34))
                        .foregroundColor(.orange)
                    Text(model.objects.isEmpty ? "还没有照片或视频" : "当前筛选下没有内容")
                        .font(.system(size: 16, weight: .semibold))
                    Text(model.objects.isEmpty ? "确认相机存储卡有内容后点右上角刷新。" : "换一个筛选条件试试。")
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        } else {
            ZStack(alignment: .bottomTrailing) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            Color.clear.frame(height: 0).id("top")
                            ForEach(groupedByDay, id: \.day) { group in
                                Text("\(group.day) · \(group.items.count)")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.secondary)
                                    .padding(.leading, 8)
                                    .padding(.top, 8)
                                    .padding(.bottom, 2)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 3)], spacing: 3) {
                                    ForEach(group.items, id: \.key) { obj in
                                        ThumbCell(
                                            obj: obj,
                                            selected: selection.contains(obj.key),
                                            onTap: { previewTarget = PreviewTarget(key: obj.key) },
                                            onToggleSelect: { toggleSelection(obj) }
                                        )
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 3)
                        .padding(.top, 3)
                        .padding(.bottom, 16)
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(key: LibraryScrollOffsetKey.self, value: geo.frame(in: .named("libraryScroll")).minY)
                            }
                        )
                    }
                    .coordinateSpace(name: "libraryScroll")
                    .onPreferenceChange(LibraryScrollOffsetKey.self) { y in
                        let down = y < -600
                        if down != scrolledDown { scrolledDown = down }
                    }
                    .onChange(of: scrollResetToken) { _ in
                        proxy.scrollTo("top", anchor: .top)
                    }
                }
                if scrolledDown {
                    Button {
                        withAnimation { scrolledDown = false }
                    } label: {
                        Text("↑ 最新")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.orange)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(Color(.separator), lineWidth: 1))
                            .shadow(radius: 3)
                    }
                    .padding(14)
                    .accessibilityLabel("回到最新")
                }
            }
        }
    }

    private func toggleSelection(_ obj: CameraObjectRecord) {
        if selection.contains(obj.key) {
            selection.remove(obj.key)
        } else {
            selection.insert(obj.key)
        }
    }

    // MARK: Selection bottom bar

    private var selectionBar: some View {
        let allSelected = !visible.isEmpty && visible.allSatisfy { selection.contains($0.key) }
        return HStack(spacing: 8) {
            Button {
                if allSelected {
                    selection = []
                } else {
                    selection.formUnion(visible.map { $0.key })
                }
            } label: {
                Text(allSelected ? "取消" : "全选")
                    .font(.system(size: 12))
            }
            Spacer()
            Button {
                let chosen = selectedObjects
                guard !chosen.isEmpty else { return }
                model.enqueueBrowse(chosen)
                selection = []
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 14))
                    Text("下载 (\(selectedObjects.count))")
                        .font(.system(size: 13, weight: .medium))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color.orange)
                .foregroundColor(.black)
                .cornerRadius(8)
            }
            .disabled(selectedObjects.isEmpty)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemGroupedBackground))
    }
}

private struct LibraryScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

// MARK: - Thumbnail cell

struct ThumbCell: View {
    @EnvironmentObject var model: AppModel
    let obj: CameraObjectRecord
    let selected: Bool
    let onTap: () -> Void
    let onToggleSelect: () -> Void

    @State private var image: UIImage?

    private var connected: Bool {
        if case .connected = model.connectionState { return true }
        return false
    }

    var body: some View {
        ZStack {
            Color(.secondarySystemGroupedBackground)
            if let img = image {
                GeometryReader { geo in
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
            } else {
                VStack(spacing: 2) {
                    if !obj.infoLoaded {
                        ProgressView().scaleEffect(0.65)
                    } else {
                        Text((obj.ext.isEmpty ? "IMG" : obj.ext).uppercased())
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.secondary.opacity(0.75))
                        Text("#\(obj.handle)")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary.opacity(0.5))
                    }
                }
            }

            // Bottom gradient for legibility
            VStack {
                Spacer()
                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 24)
            }

            // Top-left tag: RAW / 视频 only
            if obj.infoLoaded, let tag = tagText {
                VStack {
                    HStack {
                        Text(tag)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.55))
                            .cornerRadius(3)
                        Spacer()
                    }
                    Spacer()
                }
                .padding(5)
            }

            // Top-right lock badge (below the selection circle while in selection mode)
            if obj.isProtected {
                VStack {
                    HStack {
                        Spacer()
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.black)
                            .frame(width: 19, height: 19)
                            .background(Color.orange.opacity(0.92))
                            .clipShape(Circle())
                    }
                    Spacer()
                }
                .padding(.top, 35)
                .padding(.trailing, 6)
            }

            // Bottom info: imported mark + video duration
            VStack {
                Spacer()
                HStack(spacing: 3) {
                    if obj.imported {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.green)
                        Text("已导入")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(.green)
                    }
                    Spacer()
                    if obj.isVideo, durationMs > 0 {
                        Text(formatDuration(durationMs))
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(.white)
                    }
                }
                .padding(.horizontal, 5)
                .padding(.bottom, 4)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(selected ? Color.orange : Color.clear, lineWidth: 2)
        )
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .onLongPressGesture(minimumDuration: 0.35) { onToggleSelect() }
        .overlay(alignment: .topTrailing) { selectionButton }
        .task(id: taskKey) { await loadSmall() }
        .task(id: durationKey) { await loadDuration() }
    }

    private var tagText: String? {
        if obj.isVideo { return "视频" }
        if MediaKinds.isRaw(obj.ext) { return "RAW" }
        return nil
    }

    private var selectionButton: some View {
        Button { onToggleSelect() } label: {
            ZStack {
                Circle()
                    .fill(selected ? Color.orange : Color.black.opacity(0.35))
                    .frame(width: 21, height: 21)
                    .overlay(
                        Circle().stroke(selected ? Color.orange : Color.white.opacity(0.7), lineWidth: 1)
                    )
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.black)
                }
            }
            .frame(width: 34, height: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(1)
    }

    @State private var durationMs: Int64 = -1

    private var taskKey: String { "\(obj.key)|\(obj.fingerprint)|\(connected)" }
    private var durationKey: String { "\(obj.key)|\(obj.imported)" }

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
        guard obj.isVideo, obj.imported, durationMs <= 0 else { return }
        guard let url = model.mediaURL(for: obj) else { return }
        if let secs = await readVideoDurationSeconds(url) {
            durationMs = Int64(secs * 1000)
        }
    }
}

// MARK: - Full-screen preview overlay

struct PhotoPreviewOverlay: View {
    @EnvironmentObject var model: AppModel
    let objects: [CameraObjectRecord]
    let startKey: String
    let deleteAfter: Bool
    var lockedMode: Bool = false
    @Binding var selection: Set<String>
    var onToggleSelection: ((CameraObjectRecord) -> Void)?
    let onClose: () -> Void

    @State private var page: Int
    @State private var latestUri: String?
    @State private var latestDurationMs: Int64 = -1
    @State private var widthMeta: Int = 0
    @State private var heightMeta: Int = 0
    @State private var playItem: PlayItem?
    @State private var showSelectToggle = true

    struct PlayItem: Identifiable {
        let url: URL
        var id: String { url.absoluteString }
    }

    init(objects: [CameraObjectRecord], startKey: String, deleteAfter: Bool, lockedMode: Bool = false,
         selection: Binding<Set<String>>, onToggleSelection: ((CameraObjectRecord) -> Void)? = nil,
         onClose: @escaping () -> Void) {
        self.objects = objects
        self.startKey = startKey
        self.deleteAfter = deleteAfter
        self.lockedMode = lockedMode
        self._selection = selection
        self.onToggleSelection = onToggleSelection
        self.onClose = onClose
        let idx = objects.firstIndex { $0.key == startKey } ?? 0
        self._page = State(initialValue: idx)
    }

    private var connected: Bool {
        if case .connected = model.connectionState { return true }
        return false
    }

    private var safePage: Int {
        min(max(page, 0), max(0, objects.count - 1))
    }

    var body: some View {
        ZStack {
            Color(red: 0.03, green: 0.035, blue: 0.043).ignoresSafeArea()
            if objects.isEmpty {
                Color.clear.onAppear { onClose() }
            } else {
                let latest = objects[safePage]
                VStack(spacing: 0) {
                    topBar(latest)
                    TabView(selection: $page) {
                        ForEach(Array(objects.enumerated()), id: \.element.key) { idx, obj in
                            PreviewPage(obj: obj, connected: connected)
                                .tag(idx)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    bottomPanel(latest)
                }
                .task(id: "\(safePage)|\(connected)|\(objects.count)") {
                    if !connected { return }
                    for idx in [safePage + 1, safePage - 1] where idx >= 0 && idx < objects.count {
                        let obj = objects[idx]
                        let thumbs = model.thumbs
                        DispatchQueue.global(qos: .utility).async { _ = thumbs.largeFile(obj) }
                    }
                }
                .task(id: latest.key) { await resolveLatestMeta(latest) }
            }
        }
        .preferredColorScheme(.dark)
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

    private func topBar(_ latest: CameraObjectRecord) -> some View {
        let metaParts: [String] = {
            var parts: [String] = []
            if latest.isVideo { parts.append("视频") }
            if !latest.ext.isEmpty { parts.append(latest.ext.uppercased()) }
            if latest.size > 0 { parts.append(formatBytes(latest.size)) }
            let w = latest.width > 0 ? latest.width : widthMeta
            let h = latest.height > 0 ? latest.height : heightMeta
            if w > 0 && h > 0 { parts.append("\(w)×\(h)") }
            let dur = formatDuration(latestDurationMs > 0 ? latestDurationMs : -1)
            if !dur.isEmpty { parts.append(dur) }
            let date = formatDateTime(latest.captureTimeMs)
            if date != "—" { parts.append(date) }
            parts.append("\(safePage + 1)/\(objects.count) · 左右滑动切换")
            return parts
        }()
        return HStack(alignment: .center, spacing: 4) {
            Button { onClose() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
            }
            .frame(width: 40, height: 40)
            .accessibilityLabel("返回")
            VStack(alignment: .leading, spacing: 1) {
                Text(latest.filename.isEmpty ? (latest.isVideo ? "视频 #\(latest.handle)" : "照片 #\(latest.handle)") : latest.filename)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(metaParts.joined(separator: " · "))
                    .font(.system(size: 11))
                    .foregroundColor(Color.white.opacity(0.55))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if latest.isProtected {
                PreviewPill(text: "已锁定", color: .orange, icon: "lock.fill")
            }
            if showSelectToggle, let onToggle = onToggleSelection {
                let checked = selection.contains(latest.key)
                Button { onToggle(latest) } label: {
                    Image(systemName: checked ? "checkmark.circle.fill" : "plus.circle")
                        .font(.system(size: 19))
                        .foregroundColor(checked ? .orange : .white)
                }
                .frame(width: 40, height: 40)
                .accessibilityLabel(checked ? "取消选中" : "选中")
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 4)
    }

    @ViewBuilder private func bottomPanel(_ latest: CameraObjectRecord) -> some View {
        let activeTask = model.activeTask(for: latest)
        let importedOrDone = latest.imported || activeTask?.status == TaskStatus.completed
        let statusText: String = {
            if let t = activeTask, TaskStatus.inProgress.contains(t.status) {
                return "\(statusLabel(t.status)) · \(Int(t.progress * 100))%（\(formatBytes(t.committedOffset)) / \(formatBytes(t.totalBytes))）"
            }
            if let t = activeTask, t.status == TaskStatus.failed {
                return "上次传输失败：\(t.error ?? "未知原因")"
            }
            if let t = activeTask, t.status == TaskStatus.completed, t.deleteAfterTransfer {
                if t.deleteDone { return "已导入手机并删除相机原片 · \(formatBytes(latest.size))" }
                if let err = t.deleteError { return "已导入手机；删除相机原片失败：\(err)" }
                return "已导入手机；等待删除相机原片"
            }
            if importedOrDone { return "已导入手机 · \(formatBytes(latest.size))" }
            if latest.infoLoaded && latest.size > 0 { return "尚未导入 · \(formatBytes(latest.size))" }
            return "尚未导入"
        }()
        let statusColor: Color = {
            if activeTask?.deleteError != nil { return .red }
            if importedOrDone { return .green }
            if activeTask?.status == TaskStatus.failed { return .red }
            return .orange
        }()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(statusText)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(statusColor)
                        .lineLimit(2)
                    Text("存储位置：\(latest.storageId == 0xFFFFFFFF ? "机内内存" : "SD 卡")")
                        .font(.system(size: 11))
                        .foregroundColor(Color.white.opacity(0.55))
                    if deleteAfter && !latest.imported && activeTask == nil {
                        Text("提示：下载成功后删除相机原片")
                            .font(.system(size: 11))
                            .foregroundColor(.red)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 4)
                if importedOrDone {
                    PreviewPill(text: "已导入", color: .green, icon: "checkmark.circle.fill")
                }
            }

            if let t = activeTask, t.status == TaskStatus.failed {
                Button { model.retryTask(t.id) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                        Text("重试")
                    }
                    .font(.system(size: 14))
                    .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(PrimaryButtonStyle())
            } else if !latest.imported && activeTask == nil {
                Button {
                    if lockedMode { model.enqueueLocked([latest]) } else { model.enqueueBrowse([latest]) }
                    model.ensureServiceForTransfer()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle")
                        Text(deleteAfter ? "下载并删除" : "下载")
                    }
                    .font(.system(size: 14, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(PrimaryButtonStyle(enabled: connected && latest.infoLoaded && latest.size > 0))
                .disabled(!(connected && latest.infoLoaded && latest.size > 0))
            } else if !latest.imported, let t = activeTask {
                Text(statusLabel(t.status))
                    .font(.system(size: 14))
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Color.white.opacity(0.12))
                    .foregroundColor(Color.white.opacity(0.45))
                    .cornerRadius(8)
            } else if latest.isVideo && importedOrDone {
                Button {
                    if let url = model.mediaURL(for: latest) ?? latestUri.flatMap({ URL(string: $0) }) {
                        playItem = PlayItem(url: url)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "play.fill")
                        Text("播放")
                    }
                    .font(.system(size: 14, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(PrimaryButtonStyle(enabled: resolvedPlayURL(latest) != nil))
                .disabled(resolvedPlayURL(latest) == nil)
            }

            if let t = activeTask, t.status == TaskStatus.failed {
                Text("其他文件继续排队。")
                    .font(.system(size: 11))
                    .foregroundColor(Color.white.opacity(0.55))
            }
            if !connected && activeTask == nil {
                Text("当前未连接相机，无法加载大预览；已缓存的缩略图仍可离线查看。")
                    .font(.system(size: 11))
                    .foregroundColor(Color.white.opacity(0.55))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 26)
        .background(Color(red: 0.07, green: 0.075, blue: 0.09))
    }

    private func resolvedPlayURL(_ latest: CameraObjectRecord) -> URL? {
        if let url = model.mediaURL(for: latest) { return url }
        if let uri = latestUri { return model.files.resolve(mediaUri: uri) }
        return nil
    }

    private func resolveLatestMeta(_ latest: CameraObjectRecord) async {
        latestDurationMs = -1
        widthMeta = 0
        heightMeta = 0
        latestUri = nil
        guard latest.isVideo else { return }
        let task = model.activeTask(for: latest)
        if latest.imported || task?.status == TaskStatus.completed {
            if let url = model.mediaURL(for: latest) {
                latestUri = url.absoluteString
                if let meta = await readVideoMeta(url) {
                    latestDurationMs = meta.durationMs
                    widthMeta = meta.width
                    heightMeta = meta.height
                }
            } else if let uri = task?.mediaUri {
                latestUri = uri
            }
        }
    }
}

private struct PreviewPill: View {
    let text: String
    let color: Color
    let icon: String

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 9, weight: .bold))
            Text(text).font(.system(size: 10, weight: .semibold))
        }
        .foregroundColor(color)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(color.opacity(0.16))
        .clipShape(Capsule())
    }
}

private struct PrimaryButtonStyle: ButtonStyle {
    var enabled: Bool = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundColor(enabled ? .black : .black.opacity(0.4))
            .background((enabled ? Color.orange : Color.orange.opacity(0.4)).opacity(configuration.isPressed ? 0.8 : 1))
            .cornerRadius(8)
    }
}

// MARK: - Preview page

struct PreviewPage: View {
    @EnvironmentObject var model: AppModel
    let obj: CameraObjectRecord
    let connected: Bool
    @State private var image: UIImage?
    @State private var loading = false

    var body: some View {
        ZStack {
            Color.black
            if let img = image {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .padding(4)
            } else {
                Text("暂无预览")
                    .font(.system(size: 13))
                    .foregroundColor(Color.white.opacity(0.5))
            }
            if loading {
                VStack {
                    Spacer()
                    HStack(spacing: 7) {
                        ProgressView().scaleEffect(0.7).tint(.orange)
                        Text("正在加载大预览…")
                            .font(.system(size: 11))
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.6))
                    .clipShape(Capsule())
                    .padding(.bottom, 14)
                }
            }
        }
        .task(id: "\(obj.key)|\(connected)") { await load() }
    }

    private func load() async {
        let cacheKey = "large:" + obj.key
        if let cached = ThumbImageCache.shared.get(cacheKey) {
            image = cached
            return
        }
        let thumbs = model.thumbs
        let objCopy = obj
        let isConnected = connected
        if isConnected { loading = true }
        let result: (UIImage?, Bool) = await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                var usedLarge = false
                var url: URL? = thumbs.cachedLarge(objCopy)
                if url != nil { usedLarge = true }
                if url == nil && isConnected {
                    url = thumbs.largeFile(objCopy)
                    usedLarge = url != nil
                }
                if url == nil {
                    url = thumbs.cachedSmall(objCopy)
                    usedLarge = false
                }
                var img: UIImage?
                if let u = url, let data = try? Data(contentsOf: u) {
                    img = UIImage(data: data)
                }
                cont.resume(returning: (img, usedLarge))
            }
        }
        loading = false
        if let img = result.0 {
            if result.1 { ThumbImageCache.shared.put(cacheKey, img) }
            if !Task.isCancelled { image = img }
        }
    }
}

// MARK: - Video helpers

func readVideoDurationSeconds(_ url: URL) async -> Double? {
    let asset = AVURLAsset(url: url)
    guard let duration = try? await asset.load(.duration) else { return nil }
    let secs = CMTimeGetSeconds(duration)
    return secs.isFinite && secs > 0 ? secs : nil
}

func readVideoMeta(_ url: URL) async -> (durationMs: Int64, width: Int, height: Int)? {
    let asset = AVURLAsset(url: url)
    guard let duration = try? await asset.load(.duration) else { return nil }
    let secs = CMTimeGetSeconds(duration)
    guard secs.isFinite && secs > 0 else { return nil }
    var w = 0
    var h = 0
    if let track = try? await asset.loadTracks(withMediaType: .video).first {
        if let size = try? await track.load(.naturalSize) {
            let transform = (try? await track.load(.preferredTransform)) ?? .identity
            let rect = CGRect(origin: .zero, size: size).applying(transform)
            w = Int(abs(rect.width))
            h = Int(abs(rect.height))
        }
    }
    return (Int64(secs * 1000), w, h)
}