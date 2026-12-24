import SwiftUI
import UIKit
import PTPCore
import AppCore

struct SettingsScreen: View {
    @EnvironmentObject var model: AppModel
    @State private var showLog = false
    @State private var showDoctor = false
    @State private var copiedSummary = false

    private var runtime: TransferRuntimeState { model.transferRuntime }
    private var summary: TransferSummary { model.transferSummary }
    private var connected: Bool {
        if case .connected = model.connectionState { return true }
        return false
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("外观") {
                    Toggle("深色主题", isOn: Binding(
                        get: { model.settings.darkTheme },
                        set: { model.settingsStore.setDarkTheme($0) }
                    ))
                }

                queueSection
                preferencesSection
                cacheSection

                Section("连接") {
                    connectionRows
                    pairingRows
                    Button("连接医生") { showDoctor = true }
                }

                Section("诊断") {
                    Toggle("记录诊断日志", isOn: Binding(
                        get: { model.settings.diagnosticsEnabled },
                        set: { model.settingsStore.setDiagnosticsEnabled($0) }
                    ))
                    Button(copiedSummary ? "已复制诊断摘要" : "复制诊断摘要") {
                        UIPasteboard.general.string = model.doctorSummaryText()
                        copiedSummary = true
                    }
                    Button("查看诊断日志") { showLog = true }
                    Button("清空日志", role: .destructive) { model.clearDiagnosticsLog() }
                }

                Section("存储与关于") {
                    Text("保存位置：文件 App → 我的 iPhone → Z50II Connect（Pictures / Movies / Downloads）。卸载 App 会同时删除该文件夹，请先把需要的照片拷出。")
                        .font(.system(size: 12))
                    Text("所有处理都在本机完成：无账号、无云端、无统计。iOS 版仅支持前台传输：切到后台连接会断开，回到 App 后自动重连并从断点续传。")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    LabeledContent("版本", value: appVersion)
                }
            }
            .navigationTitle("设置")
            .onAppear {
                model.reloadTransfer()
                model.reloadThumbCacheBytes()
            }
            .sheet(isPresented: $showDoctor) {
                ConnectionDoctorView().environmentObject(model)
            }
            .sheet(isPresented: $showLog) {
                DiagnosticLogView().environmentObject(model)
            }
        }
    }

    // MARK: - Queue section (port of Android SettingsScreen 传输队列 card)

    private var queueStatusText: String {
        if runtime.paused { return "已暂停" }
        if runtime.waitingForCamera { return "等待相机" }
        if runtime.running { return "传输中" }
        if summary.pending > 0 { return "排队 \(summary.pending)" }
        return "空闲"
    }

    private var queueStatusColor: Color {
        if runtime.paused || runtime.waitingForCamera { return .orange }
        if runtime.running { return .green }
        if summary.pending > 0 { return .orange }
        return .secondary
    }

    private var queueMessage: String {
        if !runtime.message.isEmpty { return runtime.message }
        if runtime.waitingForCamera { return "有任务在等相机重新连接，连上后自动续传。" }
        if summary.pending == 0 && !model.transferTasks.isEmpty { return "队列是空的。" }
        return "还没有传输任务。"
    }

    private var queueSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("传输队列")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(queueStatusText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(queueStatusColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(queueStatusColor.opacity(0.14)))
                }

                HStack(spacing: 8) {
                    MiniStat(label: "待传", value: "\(summary.pending)", color: .orange)
                    MiniStat(label: "失败", value: "\(summary.failed)", color: summary.failed > 0 ? .red : .secondary)
                    MiniStat(label: "已完成", value: "\(summary.completed)", color: .green)
                }

                if runtime.running {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("正在传输：\(runtime.activeName.isEmpty ? "…" : runtime.activeName)")
                            .font(.system(size: 13, weight: .medium))
                        ProgressView(value: min(1.0, max(0.0, runtime.activeProgress)))
                            .progressViewStyle(.linear)
                            .tint(.orange)
                        Text("\(Int(runtime.activeProgress * 100))% · \(formatSpeed(runtime.speedBytesPerSec)) · 剩余 \(formatEta(runtime.etaSeconds)) · \(runtime.message)")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .padding(.top, 2)
                } else {
                    Text(queueMessage)
                        .font(.system(size: 12))
                        .foregroundColor(runtime.waitingForCamera ? .orange : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if summary.pending > 0 || runtime.running || runtime.paused {
                    Button {
                        model.setQueuePaused(!model.settings.queuePaused)
                    } label: {
                        Text(model.settings.queuePaused ? "继续传输（从断点续传）" : (runtime.running ? "暂停队列（保留断点）" : "暂停队列"))
                            .font(.system(size: 13, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Color.orange.opacity(0.16))
                            .foregroundColor(.orange)
                            .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                }

                if summary.pending > 0 || summary.failed > 0 {
                    HStack(spacing: 8) {
                        if summary.failed > 0 {
                            Button {
                                model.retryAllFailed()
                            } label: {
                                Text("重试 (\(summary.failed))")
                                    .font(.system(size: 12))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(Color.orange.opacity(0.16))
                                    .foregroundColor(.orange)
                                    .cornerRadius(8)
                            }
                            .buttonStyle(.plain)
                        }
                        if summary.pending > 0 {
                            Button {
                                model.cancelAllPending()
                            } label: {
                                Text("全部取消")
                                    .font(.system(size: 12))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(.separator), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if !model.transferTasks.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(Array(model.transferTasks.prefix(2)), id: \.id) { task in
                            QueueTaskRowView(task: task)
                        }
                    }
                    .padding(.top, 2)
                    Button {
                        model.showQueueSheet = true
                    } label: {
                        Text(model.transferTasks.count > 2 ? "全部 (\(model.transferTasks.count)) →" : "队列 →")
                            .font(.system(size: 12))
                            .foregroundColor(.orange)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - Preferences

    private var preferencesSection: some View {
        Section {
            Picker("自动传输格式", selection: Binding(
                get: { model.settings.transferFormat },
                set: { model.settingsStore.setTransferFormat($0) }
            )) {
                ForEach(TransferFormat.allCases, id: \.self) { f in
                    Text(f.label).tag(f)
                }
            }
            Toggle("导入之前已锁定的照片", isOn: Binding(
                get: { model.settings.importPreviouslyLocked },
                set: { model.setImportPreviouslyLocked($0) }
            ))
            Toggle("自动重连相机", isOn: Binding(
                get: { model.settings.autoReconnect },
                set: { model.settingsStore.setAutoReconnect($0) }
            ))
            Toggle("连接后自动配对相机", isOn: Binding(
                get: { model.settings.autoPairSmartDevice },
                set: { model.settingsStore.setAutoPairSmartDevice($0) }
            ))
        } header: {
            Text("传输偏好")
        } footer: {
            Text(model.settings.importPreviouslyLocked
                 ? "导入旧锁定开启：传所有未导入的锁定照片和视频。自动重连：断线或相机休眠时自动重连，重连后继续队列。"
                 : "导入旧锁定关闭：现有锁定内容不传，只传之后新锁定的。自动重连：断线或相机休眠时自动重连，重连后继续队列。")
        }
    }

    // MARK: - Cache

    private var cacheSection: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("缩略图缓存")
                        .font(.system(size: 14, weight: .medium))
                    Text("\(formatBytes(model.thumbCacheBytes)) / 约 450 MB")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("清理") { model.clearThumbCache() }
                    .font(.system(size: 12))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .overlay(Capsule().stroke(Color(.separator), lineWidth: 1))
                    .buttonStyle(.plain)
            }
        } header: {
            Text("缓存与存储")
        } footer: {
            Text("JPEG/HEIF → Pictures/Z50II Connect；NEF 及伴随大预览在 Pictures/Z50II Connect 内；视频 → Movies/Z50II Connect。手动下载不受传输格式限制。")
        }
    }

    // MARK: - Connection rows

    @ViewBuilder private var connectionRows: some View {
        switch model.connectionState {
        case .connected(let info):
            LabeledContent("相机", value: info.cameraName)
            LabeledContent("地址", value: "\(info.host):\(info.port)")
            LabeledContent("方式", value: info.topology == SettingsStore.topologyAp ? "手机连相机 Wi-Fi" : "相机连手机热点")
            if let key = model.cameraKey {
                LabeledContent("相机标识", value: key)
            }
            if !model.settings.lastTopology.isEmpty || !model.settings.lastHost.isEmpty {
                Text("上次成功：\(model.settings.lastTopology.isEmpty ? "—" : model.settings.lastTopology) \(model.settings.lastHost.isEmpty ? model.settings.lastSsid : model.settings.lastHost)（\(model.settings.lastPort)）")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
            Button("断开连接", role: .destructive) { model.connection.disconnect() }
        case .reconnecting(let attempt, _, _, _, _):
            Text("正在重连（第 \(attempt) 次尝试）")
                .font(.system(size: 13))
                .foregroundColor(.orange)
            Button("断开连接", role: .destructive) { model.connection.disconnect() }
        case .preparing:
            Text("正在连接…").foregroundColor(.secondary)
        case .failed(let message, _, _):
            Text("连接失败：\(message)").foregroundColor(.red).font(.system(size: 13))
        default:
            Text("尚未连接相机").foregroundColor(.secondary)
        }
        if !model.settings.lastHost.isEmpty {
            Button("忘记上次连接", role: .destructive) { model.settingsStore.forgetConnection() }
        }
    }

    @ViewBuilder private var pairingRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("相机配对")
                .font(.system(size: 14, weight: .semibold))
            Text("相机停在「连接向导」或退出就断连时，在这里完成配对；配对后相机会记住本机。")
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if !model.settings.smartPairedCameraKey.isEmpty {
                Text("本机已完成配对（重置相机网络设置或换相机后需重新配对）")
                    .font(.system(size: 11))
                    .foregroundColor(.green)
            }
            let p = model.pairing
            if p.running {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(p.message)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if p.done {
                Text(p.message)
                    .font(.system(size: 12))
                    .foregroundColor(.green)
                    .fixedSize(horizontal: false, vertical: true)
            } else if p.error {
                Text(p.message)
                    .font(.system(size: 12))
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                model.connection.pairCamera()
            } label: {
                Text(pairButtonTitle)
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .disabled(!connected || p.running)
            if !connected {
                Text("需要先连上相机才能配对。")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var pairButtonTitle: String {
        let p = model.pairing
        if p.running { return "正在配对…若相机弹出确认请按 OK / J" }
        if !model.settings.smartPairedCameraKey.isEmpty { return "重新配对相机" }
        return "配对相机"
    }

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }
}

private struct MiniStat: View {
    let label: String
    let value: String
    let color: Color

    var body: some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(color)
            Text(label)
                .font(.system(size: 10))
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(.tertiarySystemGroupedBackground))
        .cornerRadius(12)
    }
}