import SwiftUI
import PTPCore
import AppCore

// MARK: - Live screen (M6, port of ui/LiveScreen.kt 即拍即传)

struct LiveScreen: View {
    @EnvironmentObject var model: AppModel
    @State private var showAllLiveTasks = false
    @State private var showDeleteInfo = false

    private var live: LiveState { model.liveState }
    private var runtime: TransferRuntimeState { model.transferRuntime }
    private var summary: TransferSummary { model.transferSummary }

    private var connected: Bool {
        if case .connected = model.connectionState { return true }
        return false
    }

    private var liveTasks: [TransferTaskRecord] {
        model.transferTasks.filter { $0.mode == ObjectKeys.modeLive }
    }

    private var statusColor: Color {
        if live.active && live.paused { return .orange }
        if live.active { return .green }
        return .secondary
    }

    private var iconColor: Color {
        live.active ? .green : .orange
    }

    private var statusTitle: String {
        if live.active && live.paused { return "等待相机连接" }
        if live.active { return "监听中" }
        return "未开启"
    }

    private var shortStatus: String {
        if live.active && live.paused { return "等待连接" }
        if live.active { return "监听中" }
        return "未开启"
    }

    private var formatText: String {
        switch model.settings.transferFormat {
        case .jpeg: return "JPEG"
        case .raw: return "RAW"
        case .all: return "全部"
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ConnectionSummaryBar()
                HStack {
                    Text("即拍即传")
                        .font(.system(size: 22, weight: .bold))
                    Spacer()
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 7, height: 7)
                        Text(shortStatus)
                            .font(.system(size: 11))
                            .foregroundColor(statusColor)
                    }
                }
                .padding(.top, 2)

                heroCard

                if !liveTasks.isEmpty {
                    Text("即拍记录")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.top, 2)
                    let visible = showAllLiveTasks ? liveTasks : Array(liveTasks.prefix(2))
                    LazyVStack(spacing: 8) {
                        ForEach(visible, id: \.id) { task in
                            LiveTaskRow(task: task, onRetry: { model.retryTask(task.id) })
                        }
                    }
                    if liveTasks.count > 2 {
                        Button {
                            showAllLiveTasks.toggle()
                        } label: {
                            Text(showAllLiveTasks ? "收起" : "全部 \(liveTasks.count)")
                                .font(.system(size: 12))
                                .foregroundColor(.orange)
                                .padding(.vertical, 4)
                                .padding(.horizontal, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 110)
        }
        .background(Color(.systemGroupedBackground))
        .alert("传完删原片", isPresented: $showDeleteInfo) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("开启后，新拍的照片和视频传输并校验成功后会从相机存储卡中删除。\n\n删除前会逐个校验文件完整性，删除后无法恢复。")
        }
    }

    // MARK: Hero card

    private var heroCard: some View {
        CardBox {
            ZStack(alignment: .topTrailing) {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color.orange.opacity(0.14), Color.clear],
                            center: .center, startRadius: 0, endRadius: 95
                        )
                    )
                    .frame(width: 190, height: 190)
                    .offset(x: 30, y: -30)
                VStack(spacing: 0) {
                    ZStack {
                        Circle()
                            .stroke(iconColor.opacity(0.16), lineWidth: 1)
                            .frame(width: 84, height: 84)
                        Circle()
                            .stroke(iconColor.opacity(0.28), lineWidth: 1)
                            .frame(width: 64, height: 64)
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color.orange.opacity(0.55), Color.orange.opacity(0.24)],
                                    startPoint: .top, endPoint: .bottom
                                )
                            )
                            .frame(width: 46, height: 46)
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 20))
                            .foregroundColor(iconColor)
                    }
                    .padding(.top, 4)

                    Text(statusTitle)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(iconColor)
                        .padding(.top, 12)
                    Text(live.active ? "新拍照片和视频自动传" : "开启后自动传新拍照片和视频")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .padding(.top, 3)

                    if live.active {
                        Button {
                            model.disableLive()
                        } label: {
                            Text("关闭即拍即传")
                                .font(.system(size: 15, weight: .medium))
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color(.separator), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 16)
                    } else {
                        Button {
                            model.enableLive()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "bolt.fill")
                                Text("开启即拍即传")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            .foregroundColor(.black)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(
                                RoundedRectangle(cornerRadius: 16)
                                    .fill(LinearGradient(
                                        colors: [Color.orange, Color(red: 1.0, green: 0.62, blue: 0.0)],
                                        startPoint: .topLeading, endPoint: .bottomTrailing
                                    ))
                            )
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 16)
                    }

                    // Delete-after-transfer chip + format caption
                    HStack(spacing: 6) {
                        Button { model.setDeleteAfterLive(!model.settings.deleteAfterLive) } label: {
                            HStack(spacing: 5) {
                                Image(systemName: model.settings.deleteAfterLive ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 13))
                                Text("传完删原片")
                                    .font(.system(size: 12))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .foregroundColor(model.settings.deleteAfterLive ? .orange : .secondary)
                            .background(
                                Capsule().fill(model.settings.deleteAfterLive ? Color.orange.opacity(0.14) : Color(.tertiarySystemGroupedBackground))
                            )
                            .overlay(
                                Capsule().stroke(model.settings.deleteAfterLive ? Color.orange.opacity(0.55) : Color(.separator), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        Button {
                            showDeleteInfo = true
                        } label: {
                            Image(systemName: "info.circle")
                                .font(.system(size: 14))
                                .foregroundColor(.secondary)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("传完删原片说明")
                        Spacer(minLength: 4)
                        Text("照片 \(formatText) · 视频")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .padding(.top, 10)

                    if live.active {
                        HStack(spacing: 8) {
                            StatBox(label: "基线", value: "\(live.baselineCount)")
                            StatBox(label: "发现", value: "\(live.detected)")
                            StatBox(label: "待传", value: "\(summary.pending)")
                        }
                        .padding(.top, 14)
                        if !live.lastDetectedName.isEmpty {
                            Text("最近发现：\(live.lastDetectedName)")
                                .font(.system(size: 12))
                                .foregroundColor(.orange)
                                .padding(.top, 10)
                        }
                    }

                    if !live.lastMessage.isEmpty {
                        Text(live.lastMessage)
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .lineSpacing(2)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 10)
                    }

                    if !connected && live.active {
                        Text("当前相机未连接：保持 App 在前台，连上相机后自动继续。")
                            .font(.system(size: 11))
                            .foregroundColor(.orange)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 8)
                    }

                    if live.active {
                        if runtime.running && !runtime.activeName.isEmpty {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .scaleEffect(0.7)
                                    .tint(.orange)
                                Text("正在传：\(runtime.activeName) \(Int(runtime.activeProgress * 100))%")
                                    .font(.system(size: 12))
                                    .foregroundColor(.orange)
                            }
                            .padding(.top, 10)
                        } else if runtime.waitingForCamera {
                            Text("有 \(summary.pending) 项等待传输，正在等相机重新连上后自动续传。")
                                .font(.system(size: 12))
                                .foregroundColor(.orange)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 10)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18)
                .padding(.vertical, 20)
            }
            .clipped()
        }
    }
}

private struct StatBox: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(size: 20, weight: .bold))
            Text(label)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color(.tertiarySystemGroupedBackground))
        .cornerRadius(14)
    }
}

private struct LiveTaskRow: View {
    let task: TransferTaskRecord
    let onRetry: () -> Void

    var body: some View {
        CardBox(padding: 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(task.filename.isEmpty ? "对象 #\(task.handle)" : task.filename)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(formatBytes(task.totalBytes)) · \(formatDateTime(task.createdAt))")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .padding(.top, 2)
                    statusText
                        .padding(.top, 3)
                }
                Spacer(minLength: 4)
                trailing
            }
        }
    }

    @ViewBuilder private var statusText: some View {
        if task.status == TaskStatus.completed {
            Text(completedNote)
                .font(.system(size: 11))
                .foregroundColor(task.deleteError != nil ? .red : .green)
                .lineLimit(2)
        } else if task.status == TaskStatus.failed {
            Text("失败：\(task.error ?? "未知原因")")
                .font(.system(size: 11))
                .foregroundColor(.red)
                .lineLimit(2)
        } else {
            Text("\(statusLabel(task.status)) \(Int(task.progress * 100))% · \(formatBytes(task.committedOffset)) / \(formatBytes(task.totalBytes))")
                .font(.system(size: 11))
                .foregroundColor(.orange)
                .lineLimit(1)
        }
    }

    private var completedNote: String {
        if task.deleteAfterTransfer && task.deleteDone { return "已导入并删除相机原片" }
        if task.deleteAfterTransfer, let err = task.deleteError { return "已导入；删除相机原片失败：\(err)" }
        if task.deleteAfterTransfer { return "已导入；等待删除相机原片" }
        return "已导入"
    }

    @ViewBuilder private var trailing: some View {
        if task.status == TaskStatus.completed {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 20))
                .foregroundColor(.green)
        } else if task.status == TaskStatus.failed {
            Button(action: onRetry) {
                Text("重试")
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .overlay(Capsule().stroke(Color(.separator), lineWidth: 1))
            }
            .buttonStyle(.plain)
        } else {
            ProgressView()
                .scaleEffect(0.8)
                .tint(.orange)
        }
    }
}