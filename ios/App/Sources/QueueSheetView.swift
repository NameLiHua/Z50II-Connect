import SwiftUI
import AppCore

// MARK: - Queue formatting helpers (port of Components.kt / AppRoot.kt / LiveScreen.kt)

func formatSpeed(_ bytesPerSec: Int64) -> String {
    if bytesPerSec <= 0 { return "—" }
    if bytesPerSec >= 1024 * 1024 {
        return String(format: "%.1f MB/s", Double(bytesPerSec) / 1024.0 / 1024.0)
    }
    if bytesPerSec >= 1024 {
        return String(format: "%.0f KB/s", Double(bytesPerSec) / 1024.0)
    }
    return "\(bytesPerSec) B/s"
}

func formatEta(_ seconds: Int64) -> String {
    if seconds < 0 { return "—" }
    if seconds >= 3600 {
        return String(format: "%d小时%02d分", seconds / 3600, (seconds % 3600) / 60)
    }
    if seconds >= 60 {
        return String(format: "%d分%02d秒", seconds / 60, seconds % 60)
    }
    return "\(seconds)秒"
}

func queueModeLabel(_ task: TransferTaskRecord) -> String {
    if task.kind.uppercased() == "VIDEO" && task.mode != ObjectKeys.modeLive {
        return "视频下载"
    }
    switch task.mode {
    case ObjectKeys.modeLive: return "即拍即传"
    case ObjectKeys.modeLocked: return "锁定"
    default: return "浏览下载"
    }
}

private func queueStatusColor(_ status: String) -> Color {
    switch status {
    case TaskStatus.completed: return .green
    case TaskStatus.failed: return .red
    case TaskStatus.cancelled: return .secondary
    default: return .orange
    }
}

/// Text describing what happened to the camera original after a completed transfer.
func deleteAfterNote(for task: TransferTaskRecord) -> String? {
    guard task.status == TaskStatus.completed, task.deleteAfterTransfer else { return nil }
    if task.deleteDone { return "已保存 · 已删除相机原片" }
    if let err = task.deleteError { return "已保存手机；删除相机原片失败：\(err)" }
    return "已保存手机 · 等待删除相机原片"
}

// MARK: - Queue task row (shared by QueueSheetView and SettingsScreen)

struct QueueTaskRowView: View {
    @EnvironmentObject var model: AppModel
    let task: TransferTaskRecord

    private var inProgress: Bool { TaskStatus.inProgress.contains(task.status) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(task.filename.isEmpty ? "对象 #\(task.handle)" : task.filename)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text("\(task.ext.uppercased()) · \(formatBytes(task.totalBytes)) · \(queueModeLabel(task))")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(statusLabel(task.status))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(queueStatusColor(task.status))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(queueStatusColor(task.status).opacity(0.14)))
            }

            if inProgress {
                ProgressView(value: min(1.0, max(0.0, task.progress)))
                    .progressViewStyle(.linear)
                    .tint(.orange)
                    .padding(.top, 5)
                Text("\(Int(task.progress * 100))% · \(formatBytes(task.committedOffset)) / \(formatBytes(task.totalBytes))" + (task.attempts > 0 ? " · 重试 \(task.attempts)/5" : ""))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .padding(.top, 3)
                if let err = task.error, !err.isEmpty {
                    Text("上次中断：\(err)")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                        .padding(.top, 1)
                }
            } else if task.status == TaskStatus.failed {
                Text(task.error ?? "未知错误")
                    .font(.system(size: 10))
                    .foregroundColor(.red)
                    .lineLimit(2)
                    .padding(.top, 3)
            } else if let note = deleteAfterNote(for: task) {
                Text(note)
                    .font(.system(size: 10))
                    .foregroundColor(task.deleteError != nil ? .red : .green)
                    .lineLimit(2)
                    .padding(.top, 3)
            }

            if task.status == TaskStatus.failed || inProgress {
                HStack {
                    Spacer()
                    if task.status == TaskStatus.failed {
                        Button("重试") { model.retryTask(task.id) }
                            .font(.system(size: 11))
                            .buttonStyle(.plain)
                            .foregroundColor(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                    } else if inProgress {
                        Button("取消") { model.cancelTask(task.id) }
                            .font(.system(size: 11))
                            .buttonStyle(.plain)
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground))
        .cornerRadius(10)
    }
}

// MARK: - Mini transfer bar (Android AppRoot.MiniTransferBar)

struct MiniTransferBar: View {
    @EnvironmentObject var model: AppModel

    private var runtime: TransferRuntimeState { model.transferRuntime }
    private var summary: TransferSummary { model.transferSummary }

    var body: some View {
        Button {
            model.showQueueSheet = true
        } label: {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    if runtime.running {
                        ProgressView()
                            .scaleEffect(0.6)
                            .tint(.orange)
                        Text("正在传输 \(runtime.activeName.isEmpty ? "…" : runtime.activeName) \(Int(runtime.activeProgress * 100))% · \(formatSpeed(runtime.speedBytesPerSec)) · 剩 \(formatEta(runtime.etaSeconds))")
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .foregroundColor(.primary)
                    } else if runtime.paused {
                        Text("传输已暂停 · \(summary.pending) 项待传")
                            .font(.system(size: 12))
                            .foregroundColor(.orange)
                    } else if runtime.waitingForCamera {
                        ProgressView()
                            .scaleEffect(0.6)
                            .tint(.orange)
                        Text("等待相机重连 · \(summary.pending) 项待传，队列已保留")
                            .font(.system(size: 12))
                            .foregroundColor(.orange)
                            .lineLimit(1)
                    } else {
                        Text("传输队列 · \(summary.pending) 项待传" + (summary.failed > 0 ? " · \(summary.failed) 项失败" : ""))
                            .font(.system(size: 12))
                            .foregroundColor(.primary)
                    }
                    Spacer(minLength: 4)
                    Text("查看 ↑")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.orange)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                if runtime.running {
                    ProgressView(value: min(1.0, max(0.0, runtime.activeProgress)))
                        .progressViewStyle(.linear)
                        .tint(.orange)
                        .frame(height: 2)
                }
            }
            .frame(maxWidth: .infinity)
            .background(Color(.secondarySystemGroupedBackground))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Queue sheet (Android AppRoot.QueueSheet)

struct QueueSheetView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private var runtime: TransferRuntimeState { model.transferRuntime }
    private var summary: TransferSummary { model.transferSummary }

    private var subtitle: String {
        if runtime.paused {
            return "已暂停 · 待传 \(summary.pending) 项，点继续从断点续传"
        }
        if runtime.waitingForCamera {
            return "等待相机重新连接，连上后自动从断点续传"
        }
        if runtime.running {
            let name = runtime.activeName.isEmpty ? "…" : runtime.activeName
            return "正在传输 · \(name) \(Int(runtime.activeProgress * 100))% · \(formatSpeed(runtime.speedBytesPerSec)) · 剩 \(formatEta(runtime.etaSeconds))"
        }
        return "待传 \(summary.pending) · 失败 \(summary.failed) · 已完成 \(summary.completed)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("传输队列")
                        .font(.system(size: 18, weight: .bold))
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundColor(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if summary.pending > 0 || runtime.paused {
                    smallButton(runtime.paused ? "继续" : "暂停") {
                        model.setQueuePaused(!model.settings.queuePaused)
                    }
                }
                if summary.pending > 0 {
                    smallButton("全部取消") {
                        model.cancelAllPending()
                    }
                }
                Button("关闭") { dismiss() }
                    .font(.system(size: 13))
                    .buttonStyle(.plain)
                    .foregroundColor(.orange)
            }
            .padding(.top, 18)

            if model.transferTasks.isEmpty {
                Text("还没有传输任务。在“浏览”页选择照片或视频、在“锁定”页扫描锁定内容，或在“即拍”页开启即拍即传。")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .lineSpacing(3)
                    .padding(.top, 14)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(model.transferTasks, id: \.id) { task in
                            QueueTaskRowView(task: task)
                        }
                    }
                    .padding(.top, 10)
                    .padding(.bottom, 16)
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(.systemGroupedBackground))
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onAppear { model.reloadTransfer() }
    }

    private func smallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .overlay(Capsule().stroke(Color(.separator), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Tab content modifier: mini bar above the tab bar + global queue sheet

private struct TransferQueueInsetModifier: ViewModifier {
    @EnvironmentObject var model: AppModel

    private var showBar: Bool {
        let rt = model.transferRuntime
        let sum = model.transferSummary
        return rt.running || rt.waitingForCamera || rt.paused || sum.pending > 0
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if showBar {
                    MiniTransferBar()
                }
            }
            .sheet(isPresented: Binding(
                get: { model.showQueueSheet },
                set: { model.showQueueSheet = $0 }
            )) {
                QueueSheetView().environmentObject(model)
            }
    }
}

extension View {
    /// Adds the mini transfer bar (above the tab bar) and presents the queue sheet when `model.showQueueSheet` is set.
    func transferQueueInset() -> some View {
        modifier(TransferQueueInsetModifier())
    }
}