import SwiftUI
import UIKit
import PTPCore
import AppCore

struct ConnectView: View {
    @EnvironmentObject var model: AppModel
    @State private var host = ""
    @State private var showSteps = false
    @State private var showApSteps = false
    @State private var showDoctor = false
    @State private var showLog = false

    @State private var scanning = false
    @State private var scanMessage = ""
    @State private var foundHosts: [String] = []

    @State private var apScanning = false
    @State private var apScanMessage = ""
    @State private var apFoundHosts: [String] = []

    @State private var didLoad = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("连接 Z50II").font(.system(size: 22, weight: .bold))
                    Text("选一种连接方式。").font(.system(size: 12)).foregroundColor(.secondary)
                    banner
                    stepsCard
                    hotspotCard
                    apCard
                    lastSuccessLine
                    doctorEntry
                    #if DEBUG
                    demoCard
                    #endif
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("日志") { showLog = true }
                }
            }
            .sheet(isPresented: $showDoctor) {
                ConnectionDoctorView().environmentObject(model)
            }
            .sheet(isPresented: $showLog) {
                DiagnosticLogView().environmentObject(model)
            }
            .onAppear {
                if !didLoad {
                    didLoad = true
                    host = model.settings.lastHost
                }
            }
        }
    }

    // MARK: - Banner

    @ViewBuilder private var banner: some View {
        switch model.connectionState {
        case .preparing:
            HStack(spacing: 8) {
                ProgressView()
                Text("正在连接相机…")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.orange)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground))
            .cornerRadius(10)
        case .failed(let message, let hint, _):
            VStack(alignment: .leading, spacing: 6) {
                Text("连接没有成功")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.red)
                Text(message)
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
                Text(hint)
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("重试") { model.connection.retryLast() }
                        .buttonStyle(.borderedProminent)
                    Button("连接医生") { showDoctor = true }
                        .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground))
            .cornerRadius(10)
        default:
            EmptyView()
        }
    }

    // MARK: - Six steps

    private var displaySteps: [ConnectStep] {
        switch model.connectionState {
        case .preparing(let steps):
            return steps
        case .reconnecting(_, _, _, _, let steps) where !steps.isEmpty:
            return steps
        default:
            return ["手机网络已就绪", "发现相机地址", "15740 端口可达", "PTP/IP 握手", "打开 PTP 会话", "读取相机与存储卡"].map { ConnectStep($0) }
        }
    }

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("连接进度").font(.system(size: 13, weight: .semibold))
            ForEach(Array(displaySteps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: 8) {
                    stepIcon(step.state)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(index + 1). \(step.title)")
                            .font(.system(size: 13, weight: .medium))
                        if !step.detail.isEmpty {
                            Text(step.detail)
                                .font(.system(size: 11))
                                .foregroundColor(step.state == .failed ? .red : .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(10)
    }

    @ViewBuilder private func stepIcon(_ state: StepState) -> some View {
        switch state {
        case .pending:
            Image(systemName: "circle").foregroundColor(.secondary)
        case .running:
            ProgressView().scaleEffect(0.7)
        case .ok:
            Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
        case .failed:
            Image(systemName: "xmark.circle.fill").foregroundColor(.red)
        }
    }

    // MARK: - Hotspot (STA) card

    private var isBusy: Bool {
        switch model.connectionState {
        case .preparing, .reconnecting:
            return true
        default:
            return false
        }
    }

    private var hotspotCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("相机 → 我的手机热点").font(.system(size: 16, weight: .semibold))
                Spacer()
                Text("推荐 · 5GHz 更稳")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.orange)
            }
            Text("相机接入手机热点，本机扫描 15740 端口找到它。")
                .font(.system(size: 12))
                .foregroundColor(.secondary)

            Button(showSteps ? "收起操作步骤" : "查看操作步骤") { showSteps.toggle() }
                .font(.system(size: 12))

            if showSteps {
                VStack(alignment: .leading, spacing: 6) {
                    BulletHint(number: "1", text: "手机打开「个人热点」（建议 5GHz，密码至少 8 位）。")
                    BulletHint(number: "2", text: "相机：网络菜单 → 连接至智能设备 → Wi‑Fi 连接（STA mode）→ 创建配置文件，选择手机热点并输入密码。")
                    BulletHint(number: "3", text: "相机停留在「连接向导（正在将智能设备与照相机配对…）」页面，回到这里点扫描；配对会由 App 自动完成。")
                }
                Button("打开本应用设置") { openAppSettings() }
                    .font(.system(size: 13))
                    .buttonStyle(.bordered)
            }

            Button {
                scanning = true
                scanMessage = "正在探测本机私有网段的 15740 端口（约几秒）…"
                foundHosts = []
                performScan { found in
                    scanning = false
                    foundHosts = found
                    if found.isEmpty {
                        scanMessage = "没有在本机私有网段发现开放 15740 端口的设备。请确认相机已连上手机热点并停在连接向导页面，或手动输入相机 IP。"
                    } else {
                        scanMessage = "发现以下设备开放 15740 端口："
                        if host.trimmingCharacters(in: .whitespaces).isEmpty, let first = found.first {
                            host = first
                        }
                    }
                }
            } label: {
                Text(scanning ? "扫描中…" : "扫描并查找相机").font(.system(size: 13))
            }
            .buttonStyle(.borderedProminent)
            .disabled(scanning)

            if !scanMessage.isEmpty {
                Text(scanMessage)
                    .font(.system(size: 12))
                    .foregroundColor(foundHosts.isEmpty ? .orange : .green)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(foundHosts, id: \.self) { ip in
                HStack {
                    Text(ip).font(.system(size: 12, design: .monospaced))
                    Spacer()
                    Button("连接") {
                        host = ip
                        model.connection.connectHotspot(host: ip)
                    }
                    .font(.system(size: 12))
                }
            }

            TextField("相机 IP（自动填入，或手动输入）", text: $host)
                .textFieldStyle(.roundedBorder)
                .keyboardType(.numbersAndPunctuation)
                .autocapitalization(.none)
                .disableAutocorrection(true)

            HStack {
                Button("连接此地址") {
                    model.connection.connectHotspot(host: host)
                }
                .buttonStyle(.borderedProminent)
                .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty || isBusy)

                if !model.settings.lastHost.isEmpty {
                    Button("重连上次") {
                        host = model.settings.lastHost
                        model.connection.connectHotspot(host: model.settings.lastHost)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(10)
    }

    // MARK: - Camera Wi-Fi (AP) fallback card

    private var apCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("相机 Wi-Fi → 我的手机").font(.system(size: 16, weight: .semibold))
                Spacer()
                Text("兜底方案")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
            }
            Text("加入相机自己发出的热点，再按相机网关连接。")
                .font(.system(size: 12))
                .foregroundColor(.secondary)

            Button(showApSteps ? "收起操作步骤" : "查看操作步骤") { showApSteps.toggle() }
                .font(.system(size: 12))

            if showApSteps {
                VStack(alignment: .leading, spacing: 6) {
                    BulletHint(number: "1", text: "相机：网络菜单 → 连接至智能设备 → Wi-Fi 连接（相机热点模式），记下屏幕上的 Wi-Fi 名称和密码。")
                    BulletHint(number: "2", text: "打开系统「设置 → 无线局域网」，手动加入相机 Wi-Fi（密码是相机屏幕显示的 8 位密码），系统提示“无法访问互联网”时保持连接。")
                    BulletHint(number: "3", text: "回到本页点「扫描相机」；也可以填写相机网关地址（通常 192.168.1.1）后连接。")
                }
            }
            Text("iOS 不允许 App 代你切换 Wi-Fi：请先在系统设置里加入相机热点。此方式为备用入口，主推上面的「相机连我的手机热点」。")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button {
                    apScanning = true
                    apScanMessage = "正在已加入的相机局域网内扫描 15740 端口…"
                    apFoundHosts = []
                    performScan { found in
                        apScanning = false
                        apFoundHosts = found
                        if found.isEmpty {
                            apScanMessage = "没有找到开放 15740 端口的相机。请确认已在系统「无线局域网」加入相机 Wi-Fi，且相机停在 Wi-Fi 连接等待界面。"
                        } else {
                            apScanMessage = "发现以下设备开放 15740 端口："
                            if host.trimmingCharacters(in: .whitespaces).isEmpty, let first = found.first {
                                host = first
                            }
                        }
                    }
                } label: {
                    Text(apScanning ? "扫描中…" : "扫描相机").font(.system(size: 13))
                }
                .buttonStyle(.bordered)
                .disabled(apScanning)

                Button("用上方地址连接") {
                    model.connection.connectCameraWifiManual(host: host)
                }
                .buttonStyle(.bordered)
                .disabled(isBusy)
            }

            if !apScanMessage.isEmpty {
                Text(apScanMessage)
                    .font(.system(size: 12))
                    .foregroundColor(apFoundHosts.isEmpty ? .orange : .green)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(apFoundHosts, id: \.self) { ip in
                HStack {
                    Text(ip).font(.system(size: 12, design: .monospaced))
                    Spacer()
                    Button("连接") {
                        host = ip
                        model.connection.connectCameraWifiManual(host: ip)
                    }
                    .font(.system(size: 12))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(10)
    }

    private func performScan(completion: @escaping ([String]) -> Void) {
        let svc = model.connection
        DispatchQueue.global(qos: .userInitiated).async {
            let found = svc.scanHotspotHosts()
            DispatchQueue.main.async { completion(found) }
        }
    }

    // MARK: - Misc

    @ViewBuilder private var lastSuccessLine: some View {
        if !model.settings.lastHost.isEmpty {
            let topo = model.settings.lastTopology == SettingsStore.topologyAp
                ? "手机连相机 Wi-Fi「\(model.settings.lastSsid)」"
                : "热点模式"
            Text("上次成功：\(topo) · \(model.settings.lastHost)")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
        }
    }

    private var doctorEntry: some View {
        Button {
            showDoctor = true
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("连接不上？打开“连接医生”")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.primary)
                    Text("检查本地网络权限、本机私有地址、热点状态、可能占用相机的应用，并给出对应开关。")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Text("→").foregroundColor(.orange).font(.system(size: 18))
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground))
            .cornerRadius(10)
        }
        .buttonStyle(.plain)
    }

    private func openAppSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    #if DEBUG
    private var demoCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("调试：模拟相机").font(.system(size: 13, weight: .semibold))
            Text("在本机启动内置 PTP/IP 模拟相机（127.0.0.1:15740），走完整六步连接与配对流程。仅 DEBUG 构建可见。")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("启动模拟相机并连接") { model.startDemoCameraAndConnect() }
                    .buttonStyle(.borderedProminent)
                    .font(.system(size: 12))
                if model.demoRunning {
                    Button("停止模拟相机") { model.stopDemoCamera() }
                        .buttonStyle(.bordered)
                        .font(.system(size: 12))
                }
            }
            if model.demoRunning {
                Text("模拟相机运行中，配对码 1472。")
                    .font(.system(size: 11))
                    .foregroundColor(.green)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground))
        .cornerRadius(10)
    }
    #endif
}