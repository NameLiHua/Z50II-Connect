import SwiftUI
import PTPCore
import AppCore

struct SettingsScreen: View {
    @EnvironmentObject var model: AppModel
    @State private var showLog = false
    @State private var showDoctor = false

    var body: some View {
        NavigationStack {
            Form {
                Section("外观") {
                    Toggle("深色主题", isOn: Binding(
                        get: { model.settings.darkTheme },
                        set: { model.settingsStore.setDarkTheme($0) }
                    ))
                }

                Section("传输") {
                    Picker("传输格式", selection: Binding(
                        get: { model.settings.transferFormat },
                        set: { model.settingsStore.setTransferFormat($0) }
                    )) {
                        ForEach(TransferFormat.allCases, id: \.self) { f in
                            Text(f.label).tag(f)
                        }
                    }
                    Toggle("自动重连", isOn: Binding(
                        get: { model.settings.autoReconnect },
                        set: { model.settingsStore.setAutoReconnect($0) }
                    ))
                    Toggle("连接后自动配对相机", isOn: Binding(
                        get: { model.settings.autoPairSmartDevice },
                        set: { model.settingsStore.setAutoPairSmartDevice($0) }
                    ))
                    Toggle("导入之前已锁定的照片", isOn: Binding(
                        get: { model.settings.importPreviouslyLocked },
                        set: { model.settingsStore.setImportPreviouslyLocked($0) }
                    ))
                }

                Section("连接") {
                    if case .connected(let info) = model.connectionState {
                        LabeledContent("相机", value: info.cameraName)
                        LabeledContent("地址", value: "\(info.host):\(info.port)")
                        LabeledContent("方式", value: info.topology == SettingsStore.topologyAp ? "手机连相机 Wi-Fi" : "相机连手机热点")
                        if let key = model.cameraKey {
                            LabeledContent("相机标识", value: key)
                        }
                        pairingRow
                        Button("配对相机") { model.connection.pairCamera() }
                        Button("断开连接", role: .destructive) { model.connection.disconnect() }
                    } else {
                        Text("尚未连接相机").foregroundColor(.secondary)
                    }
                    Button("连接医生") { showDoctor = true }
                }

                Section("诊断") {
                    Toggle("记录诊断日志", isOn: Binding(
                        get: { model.settings.diagnosticsEnabled },
                        set: { model.settingsStore.setDiagnosticsEnabled($0) }
                    ))
                    Button("查看诊断日志") { showLog = true }
                }

                Section("存储与关于") {
                    Text("原图保存位置：文件 App → 我的 iPhone → Z50II Connect。卸载 App 会同时删除该文件夹，请先把需要的照片拷出。")
                        .font(.system(size: 12))
                    Text("所有处理都在本机完成：无账号、无云端、无统计。iOS 版仅支持前台传输：切到后台连接会断开，回到 App 后自动重连并从断点续传。")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                    LabeledContent("版本", value: appVersion)
                    if !model.settings.lastHost.isEmpty {
                        Button("忘记上次连接") { model.settingsStore.forgetConnection() }
                    }
                }
            }
            .navigationTitle("设置")
            .sheet(isPresented: $showDoctor) {
                ConnectionDoctorView().environmentObject(model)
            }
            .sheet(isPresented: $showLog) {
                DiagnosticLogView().environmentObject(model)
            }
        }
    }

    @ViewBuilder private var pairingRow: some View {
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
    }

    private var appVersion: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }
}