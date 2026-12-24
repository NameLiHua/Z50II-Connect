import Foundation
import Combine
import PTPCore

public enum StepState: String, Equatable {
    case pending, running, ok, failed
}

public struct ConnectStep: Equatable {
    public let title: String
    public var state: StepState
    public var detail: String

    public init(_ title: String, state: StepState = .pending, detail: String = "") {
        self.title = title
        self.state = state
        self.detail = detail
    }
}

public struct ConnectedInfo {
    public let cameraKey: String
    public let cameraName: String
    public let host: String
    public let port: Int
    public let topology: String
    public let device: PtpDeviceInfo
    public let cardIds: [Int64]
    public let storageInfos: [PtpStorageInfo]
}

public enum ConnectionState {
    case disconnected
    case preparing([ConnectStep])
    case connected(ConnectedInfo)
    case reconnecting(attempt: Int, nextDelayMs: Int64, lastError: String, host: String, steps: [ConnectStep])
    case failed(message: String, hint: String, host: String?)
}

public struct SmartPairingState: Equatable {
    public var running: Bool
    public var done: Bool
    public var error: Bool
    public var code: String
    public var message: String

    public init(running: Bool = false, done: Bool = false, error: Bool = false, code: String = "", message: String = "") {
        self.running = running
        self.done = done
        self.error = error
        self.code = code
        self.message = message
    }
}

public struct ActiveConfig {
    public var topology: String
    public var host: String
    public var port: Int
    public var ssid: String

    public init(topology: String, host: String, port: Int = Ptp.DEFAULT_PORT, ssid: String = "") {
        self.topology = topology
        self.host = host
        self.port = port
        self.ssid = ssid
    }
}

/// Owns discovery, PTP/IP handshake and reconnect supervision. Port of ConnectionManager.kt.
public final class ConnectionService: ObservableObject {
    public static let tag = "Connection"

    @Published public private(set) var state: ConnectionState = .disconnected
    @Published public private(set) var deviceInfo: PtpDeviceInfo?
    @Published public private(set) var storageInfos: [PtpStorageInfo] = []
    @Published public private(set) var cameraKey: String?
    @Published public private(set) var pairing = SmartPairingState()

    public var onConnected: ((ConnectedInfo) -> Void)?
    public var onDisconnected: (() -> Void)?
    public var onEvent: ((PtpEvent) -> Void)?
    private let eventLock = NSLock()
    private var eventListeners: [(PtpEvent) -> Void] = []

    /// Registers an additional camera-event listener (PTP event socket thread). Thread-safe.
    public func addEventListener(_ listener: @escaping (PtpEvent) -> Void) {
        eventLock.lock()
        eventListeners.append(listener)
        eventLock.unlock()
    }

    func dispatchEvent(_ event: PtpEvent) {
        onEvent?(event)
        eventLock.lock()
        let listeners = eventListeners
        eventLock.unlock()
        for listener in listeners { listener(event) }
    }
    public var enableDiscoveryFallback: Bool

    private let settings: SettingsStore
    private let db: AppDatabase
    private let log: DiagnosticLog
    private let lock = NSRecursiveLock()
    private let queue = DispatchQueue(label: "z50ii.connection")
    private let pairingQueue = DispatchQueue(label: "z50ii.pairing")

    private var generation = 0
    private var storedState: ConnectionState = .disconnected
    private var storedDeviceInfo: PtpDeviceInfo?
    private var storedStorageInfos: [PtpStorageInfo] = []
    private var storedCameraKey: String?
    private var storedPairing = SmartPairingState()
    private var activeClient: PtpIpClient?
    private var activeConfig: ActiveConfig?
    private var lastAttemptConfig: ActiveConfig?
    private var wakeSemaphore: DispatchSemaphore?
    private var _lastReconnectReason = ""
    private var autoPairAttempted = Set<String>()

    public init(settings: SettingsStore, db: AppDatabase, log: DiagnosticLog, enableDiscoveryFallback: Bool = true) {
        self.settings = settings
        self.db = db
        self.log = log
        self.enableDiscoveryFallback = enableDiscoveryFallback
    }

    // MARK: - Synchronous state accessors

    public var currentState: ConnectionState {
        lock.lock(); defer { lock.unlock() }
        return storedState
    }

    public var currentPairing: SmartPairingState {
        lock.lock(); defer { lock.unlock() }
        return storedPairing
    }

    public var currentCameraKey: String? {
        lock.lock(); defer { lock.unlock() }
        return storedCameraKey
    }

    public var currentDeviceInfo: PtpDeviceInfo? {
        lock.lock(); defer { lock.unlock() }
        return storedDeviceInfo
    }

    public var currentStorageInfos: [PtpStorageInfo] {
        lock.lock(); defer { lock.unlock() }
        return storedStorageInfos
    }

    public var isConnected: Bool {
        if case .connected = currentState { return true }
        return false
    }

    public func currentClient() -> PtpIpClient? {
        lock.lock(); defer { lock.unlock() }
        guard let c = activeClient, !c.isClosed, c.isSessionOpen else { return nil }
        return c
    }

    public func currentConfigSummary() -> String {
        lock.lock(); defer { lock.unlock() }
        guard let cfg = activeConfig else { return "无" }
        return "\(cfg.topology) \(cfg.host):\(cfg.port) ssid=\(cfg.ssid)"
    }

    public func stateSummary() -> String {
        switch currentState {
        case .failed(let message, let hint, _):
            return "当前错误：\(message)\n下一步：\(hint)"
        case .reconnecting(let attempt, _, let lastError, _, _):
            return "当前状态：正在自动重连（第 \(attempt) 次）。上次原因：\(lastError)"
        case .preparing:
            return "当前状态：正在连接…"
        case .connected(let info):
            return "当前状态：已连接 \(info.cameraName) @ \(info.host)"
        case .disconnected:
            return "当前状态：未连接。请先按连接页的步骤操作。"
        }
    }

    // MARK: - Publishing

    private func publishState(_ s: ConnectionState) {
        lock.lock(); storedState = s; lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.state = s }
    }

    private func publishPairing(_ p: SmartPairingState) {
        lock.lock(); storedPairing = p; lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.pairing = p }
    }

    private func publishCamera(_ key: String?, device: PtpDeviceInfo?, infos: [PtpStorageInfo]) {
        lock.lock()
        storedCameraKey = key
        storedDeviceInfo = device
        storedStorageInfos = infos
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.cameraKey = key
            self?.deviceInfo = device
            self?.storageInfos = infos
        }
    }

    private func bumpGenerationLocked() -> Int {
        generation += 1
        return generation
    }

    private func bumpGeneration() -> Int {
        lock.lock(); defer { lock.unlock() }
        return bumpGenerationLocked()
    }

    private func isCurrent(_ gen: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return generation == gen
    }

    private func lastReconnectReason() -> String {
        lock.lock(); defer { lock.unlock() }
        return _lastReconnectReason
    }

    private func publishSteps(_ attempt: Int, _ steps: [ConnectStep], _ cfg: ActiveConfig) {
        if attempt <= 0 {
            publishState(.preparing(steps))
        } else {
            publishState(.reconnecting(attempt: attempt, nextDelayMs: 0, lastError: lastReconnectReason(), host: cfg.host, steps: steps))
        }
    }

    // MARK: - Public connection API

    public func connectHotspot(host: String, port: Int = Ptp.DEFAULT_PORT) {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.isEmpty { return }
        startManualConnect(ActiveConfig(topology: SettingsStore.topologyHotspot, host: h, port: port))
    }

    /// "手机连相机 Wi-Fi" fallback: the user has already joined the camera AP manually in
    /// Settings → Wi-Fi. `host` may be empty, in which case the camera is discovered on the subnet.
    public func connectCameraWifiManual(host: String) {
        let h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        startManualConnect(ActiveConfig(topology: SettingsStore.topologyAp, host: h, port: Ptp.DEFAULT_PORT))
    }

    private func startManualConnect(_ cfg: ActiveConfig) {
        lock.lock()
        activeConfig = cfg
        lastAttemptConfig = cfg
        let gen = bumpGenerationLocked()
        let old = activeClient
        activeClient = nil
        let sem = wakeSemaphore
        wakeSemaphore = nil
        lock.unlock()
        sem?.signal()
        old?.close()
        publishPairing(SmartPairingState())
        log.i(ConnectionService.tag, "开始手动连接：topology=\(cfg.topology) host='\(cfg.host)' ssid='\(cfg.ssid)'")
        queue.async { [weak self] in
            guard let self = self else { return }
            let outcome = self.doConnect(cfg: cfg, reconnectAttempt: 0, gen: gen)
            guard self.isCurrent(gen) else { return }
            if case .failure(let message, let hint, let fatal) = outcome {
                self.log.e(ConnectionService.tag, "连接失败：\(message)")
                self.publishState(.failed(message: message, hint: hint, host: cfg.host))
                if fatal {
                    self.lock.lock()
                    self.activeConfig = nil
                    self.lock.unlock()
                }
            }
        }
    }

    public func retryLast() {
        lock.lock()
        let cfg = lastAttemptConfig
        lock.unlock()
        if let cfg = cfg { startManualConnect(cfg) }
    }

    public func tryAutoConnect() {
        let s = settings.current
        guard case .disconnected = currentState else { return }
        if s.lastTopology == SettingsStore.topologyHotspot && !s.lastHost.isEmpty {
            queue.async { [weak self] in
                guard let self = self else { return }
                if NetworkUtils.portOpen(host: s.lastHost, port: s.lastPort, timeoutMs: 700) {
                    self.startManualConnect(ActiveConfig(topology: SettingsStore.topologyHotspot, host: s.lastHost, port: s.lastPort))
                }
            }
        }
    }

    public func disconnect() {
        log.i(ConnectionService.tag, "用户主动断开连接")
        lock.lock()
        _ = bumpGenerationLocked()
        let old = activeClient
        activeClient = nil
        activeConfig = nil
        let sem = wakeSemaphore
        wakeSemaphore = nil
        lock.unlock()
        sem?.signal()
        if let old = old {
            // CloseSession does socket I/O; never block the caller (often the main thread).
            DispatchQueue.global(qos: .userInitiated).async {
                old.closeSession()
                old.close()
            }
        }
        publishCamera(nil, device: nil, infos: [])
        publishPairing(SmartPairingState())
        publishState(.disconnected)
        onDisconnected?()
    }

    public func nudgeReconnect() {
        lock.lock()
        let sem = wakeSemaphore
        lock.unlock()
        sem?.signal()
    }

    public func scanHotspotHosts() -> [String] {
        log.i(ConnectionService.tag, "热点模式：扫描本机私有网段寻找相机 15740 端口")
        let s = settings.current
        let cached = s.lastHost.isEmpty ? nil : s.lastHost
        let found = NetworkUtils.discoverHotspotHosts(cachedHost: cached, port: Ptp.DEFAULT_PORT, timeoutMs: 450)
        log.i(ConnectionService.tag, "热点模式扫描结果：\(found)")
        return found
    }

    /// Used when a command transaction fails but the event socket has not noticed EOF yet.
    public func recoverFromCommandFailure(_ reason: String) {
        lock.lock()
        let c = activeClient
        var connected = false
        if case .connected = storedState { connected = true }
        lock.unlock()
        guard let client = c, connected else { return }
        handleClientLost(client, PtpIOError(reason))
    }

    // MARK: - Smart-device pairing

    public func pairCamera() {
        guard let client = currentClient(), isConnected else {
            publishPairing(SmartPairingState(error: true, message: "请先连接相机，再点“配对相机”"))
            return
        }
        if currentPairing.running { return }
        pairingQueue.async { [weak self] in self?.runPairing(client: client, manual: true) }
    }

    public func clearPairingState() {
        publishPairing(SmartPairingState())
    }

    private func maybeAutoPairSmartDevice(client: PtpIpClient, cameraKey: String) {
        guard settings.current.autoPairSmartDevice else { return }
        guard settings.current.smartPairedCameraKey != cameraKey else { return }
        lock.lock()
        let inserted = autoPairAttempted.insert(cameraKey).inserted
        lock.unlock()
        if !inserted { return }
        pairingQueue.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            let same = self.activeClient === client && !client.isClosed
            self.lock.unlock()
            if same { self.runPairing(client: client, manual: false) }
        }
    }

    private func runPairing(client: PtpIpClient, manual: Bool) {
        lock.lock()
        let live = activeClient === client && !client.isClosed
        let key = storedCameraKey ?? ""
        lock.unlock()
        if !live {
            publishPairing(SmartPairingState(error: true, message: "相机连接已断开，配对没有执行"))
            return
        }
        log.i(ConnectionService.tag, "开始相机配对（\(manual ? "手动" : "连接后自动")）：0x9439 → 0x952B → 0x935A")
        publishPairing(SmartPairingState(running: true, message: "正在向相机注册本机。若相机屏幕弹出确认，请在相机上按 OK（J 键）…"))
        do {
            let code = try client.pairAsSmartDevice()
            if !key.isEmpty { settings.setSmartPairedCameraKey(key) }
            let codeText = code.isEmpty ? "" : "（配对码 \(code)）"
            log.i(ConnectionService.tag, "相机配对完成\(codeText)；相机应退出连接向导并保存网络")
            publishPairing(SmartPairingState(
                done: true, code: code,
                message: "配对完成\(codeText)。相机已记住本机并保存网络；若相机退出了连接向导，之后可直接连接。"
            ))
        } catch {
            let msg = "\(String(describing: type(of: error))): \(error.localizedDescription)"
            log.e(ConnectionService.tag, "相机配对失败：\(msg)", error)
            publishPairing(SmartPairingState(
                error: true,
                message: "配对失败：\(msg)。可确认相机停在连接向导后重试；不配对也能继续在当前向导页浏览和传图。"
            ))
            if !(error is PtpException) { handleClientLost(client, error) }
        }
    }

    // MARK: - Client loss & reconnect

    private func handleClientLost(_ lost: PtpIpClient, _ error: Error?) {
        lock.lock()
        if activeClient !== lost {
            lock.unlock()
            return
        }
        activeClient = nil
        let cfg = activeConfig
        let reason = error?.localizedDescription ?? "相机连接已断开"
        _lastReconnectReason = reason
        lock.unlock()
        lost.close()
        log.w(ConnectionService.tag, "连接意外中断：\(reason)")
        guard let cfg = cfg else {
            publishState(.disconnected)
            return
        }
        onDisconnected?()
        let gen = bumpGeneration()
        startReconnectLoop(cfg: cfg, initialReason: reason, gen: gen)
    }

    private static func backoff(_ attempt: Int) -> Int64 {
        if attempt <= 2 { return 2_000 }
        if attempt == 3 { return 4_000 }
        if attempt == 4 { return 8_000 }
        return 15_000
    }

    private func startReconnectLoop(cfg: ActiveConfig, initialReason: String, gen: Int) {
        queue.async { [weak self] in
            guard let self = self else { return }
            var attempt = 1
            var reason = initialReason
            while self.isCurrent(gen) {
                if !self.settings.current.autoReconnect {
                    self.log.i(ConnectionService.tag, "自动重连已关闭，停止重连")
                    if self.isCurrent(gen) {
                        self.publishState(.failed(message: "连接已断开", hint: "下一步：点击“重新连接”或回到连接页重新连接相机。", host: cfg.host))
                    }
                    break
                }
                let delayMs: Int64 = attempt == 1 ? 1_000 : ConnectionService.backoff(attempt)
                let sem = DispatchSemaphore(value: 0)
                self.lock.lock()
                self.wakeSemaphore = sem
                self._lastReconnectReason = reason
                self.lock.unlock()
                if self.isCurrent(gen) {
                    self.publishState(.reconnecting(attempt: attempt, nextDelayMs: delayMs, lastError: reason, host: cfg.host, steps: []))
                }
                _ = sem.wait(timeout: .now() + .milliseconds(Int(delayMs)))
                self.lock.lock()
                if self.wakeSemaphore === sem { self.wakeSemaphore = nil }
                self.lock.unlock()
                if !self.isCurrent(gen) { break }
                let outcome = self.doConnect(cfg: cfg, reconnectAttempt: attempt, gen: gen)
                if !self.isCurrent(gen) { break }
                switch outcome {
                case .success:
                    self.log.i(ConnectionService.tag, "自动重连成功（第 \(attempt) 次尝试）")
                    return
                case .failure(let message, let hint, let fatal):
                    reason = message
                    if fatal {
                        self.lock.lock()
                        self.activeConfig = nil
                        self.lock.unlock()
                        self.publishState(.failed(message: message, hint: hint, host: cfg.host))
                        return
                    }
                    self.log.w(ConnectionService.tag, "自动重连第 \(attempt) 次尝试失败：\(message)")
                    attempt += 1
                }
            }
        }
    }

    // MARK: - Connect state machine (6 steps)

    private enum Outcome {
        case success
        case failure(message: String, hint: String, fatal: Bool)
    }

    private struct StepFailure: Error {
        let index: Int
        let message: String
        let hint: String
        let fatal: Bool
    }

    private struct CancelledError: Error {}

    private func makeSteps() -> [ConnectStep] {
        ["手机网络已就绪", "发现相机地址", "15740 端口可达", "PTP/IP 握手", "打开 PTP 会话", "读取相机与存储卡"]
            .map { ConnectStep($0) }
    }

    private func updateStep(_ steps: [ConnectStep], _ index: Int, _ state: StepState, _ detail: String) -> [ConnectStep] {
        var copy = steps
        if index >= 0 && index < copy.count {
            copy[index].state = state
            copy[index].detail = detail
        }
        return copy
    }

    private func checkActive(_ gen: Int) throws {
        if !isCurrent(gen) { throw CancelledError() }
    }

    private func doConnect(cfg: ActiveConfig, reconnectAttempt: Int, gen: Int) -> Outcome {
        var steps = makeSteps()
        var targetHost = cfg.host
        var workingConfig = cfg
        var client: PtpIpClient?
        do {
            publishSteps(reconnectAttempt, steps, workingConfig)
            try checkActive(gen)

            // Step 1: network ready.
            if cfg.topology == SettingsStore.topologyAp {
                if reconnectAttempt > 0 {
                    steps = updateStep(steps, 0, .ok, "仍连接相机 Wi-Fi「\(cfg.ssid)」")
                } else {
                    steps = updateStep(steps, 0, .ok, "请在系统「设置 → 无线局域网」确认已加入相机 Wi-Fi「\(cfg.ssid)」")
                }
            } else {
                steps = updateStep(steps, 0, .ok, "热点模式：本机 Wi-Fi 与热点网络已就绪")
            }
            publishSteps(reconnectAttempt, steps, workingConfig)
            try checkActive(gen)

            // Step 2: discover camera address.
            steps = updateStep(steps, 1, .running, "正在确认相机地址…")
            publishSteps(reconnectAttempt, steps, workingConfig)
            if targetHost.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if cfg.topology == SettingsStore.topologyAp {
                    steps = updateStep(steps, 1, .ok, "将扫描已加入的相机局域网")
                } else {
                    throw StepFailure(index: 1, message: "没有相机地址",
                                      hint: "下一步：在连接页点击“扫描并查找相机”，或手动填写相机获取到的 IP。", fatal: false)
                }
            } else {
                steps = updateStep(steps, 1, .ok, "相机地址 \(targetHost)")
            }
            publishSteps(reconnectAttempt, steps, workingConfig)
            try checkActive(gen)

            // Step 3: TCP port reachable.
            steps = updateStep(steps, 2, .running, "正在探测 TCP \(workingConfig.port)…")
            publishSteps(reconnectAttempt, steps, workingConfig)
            var tcpStart = Date()
            var open = targetHost.isEmpty ? false : NetworkUtils.portOpen(host: targetHost, port: workingConfig.port, timeoutMs: 2_500)
            if !open && enableDiscoveryFallback {
                if cfg.topology == SettingsStore.topologyAp {
                    steps = updateStep(steps, 2, .running, "网关无响应，正在扫描已加入的相机局域网…")
                    publishSteps(reconnectAttempt, steps, workingConfig)
                }
                let found = NetworkUtils.discoverHotspotHosts(cachedHost: nil, port: workingConfig.port, timeoutMs: 380)
                if let first = found.first {
                    targetHost = first
                    workingConfig.host = first
                    lock.lock()
                    activeConfig = workingConfig
                    lastAttemptConfig = workingConfig
                    lock.unlock()
                    open = true
                    tcpStart = Date()
                }
            }
            if !open {
                let shownHost = workingConfig.host.isEmpty ? targetHost : workingConfig.host
                let failMessage = shownHost.isEmpty
                    ? "没有在局域网中找到开放 \(workingConfig.port) 端口的相机"
                    : "无法连接到 \(shownHost):\(workingConfig.port)（15740 端口不可达）"
                throw StepFailure(
                    index: 2,
                    message: failMessage,
                    hint: "下一步：① 热点模式：确认相机已连上这台手机的热点，相机 Wi-Fi 菜单显示已连接；② 相机热点模式：确认手机已加入相机 Wi-Fi 且相机仍停留在“Wi-Fi 连接”等待界面；③ 关闭 VPN；④ 回到连接页扫描或切换另一种连接方式。",
                    fatal: false
                )
            }
            let tcpMs = Int(Date().timeIntervalSince(tcpStart) * 1000)
            steps = updateStep(steps, 2, .ok, "TCP \(targetHost):\(workingConfig.port) 可达（\(tcpMs)ms）")
            publishSteps(reconnectAttempt, steps, workingConfig)
            try checkActive(gen)

            // Step 4: PTP/IP handshake.
            steps = updateStep(steps, 3, .running, "正在发送 PTP/IP Init_Command 与 Init_Event…")
            publishSteps(reconnectAttempt, steps, workingConfig)
            let handshakeStart = Date()
            var clientBox: PtpIpClient?
            let newClient = PtpIpClient(
                host: targetHost,
                port: workingConfig.port,
                friendlyName: "Z50II Connect",
                connectTimeoutMs: 5_000,
                readTimeoutMs: 12_000,
                onEvent: { [weak self] event in self?.dispatchEvent(event) },
                onDisconnect: { [weak self] error in
                    if let c = clientBox { self?.handleClientLost(c, error) }
                }
            )
            clientBox = newClient
            client = newClient
            try checkActive(gen)
            let ack: PtpInitAck
            do {
                log.i(ConnectionService.tag, "步骤4：开始 PTP/IP 握手 \(targetHost):\(workingConfig.port)")
                ack = try newClient.connect()
            } catch let e as PtpIpException {
                throw StepFailure(
                    index: 3,
                    message: "PTP/IP 握手被相机拒绝（\(e.message)）",
                    hint: "下一步：从最近任务彻底关闭 SnapBridge、尼康影速传等应用；在相机上取消之前的连接并重新进入 Wi-Fi 连接界面；重启相机 Wi-Fi 后再试。",
                    fatal: false
                )
            }
            let hsMs = Int(Date().timeIntervalSince(handshakeStart) * 1000)
            log.i(ConnectionService.tag, "握手成功：\(ack.cameraName) conn=\(ack.connectionNumber) events=\(newClient.eventsAvailable)")
            steps = updateStep(steps, 3, .ok, "握手成功：\(ack.cameraName)（\(hsMs)ms）")
            publishSteps(reconnectAttempt, steps, workingConfig)
            try checkActive(gen)

            // Step 5: open session.
            steps = updateStep(steps, 4, .running, "正在打开 PTP 会话…")
            publishSteps(reconnectAttempt, steps, workingConfig)
            do {
                try newClient.openSession()
            } catch let e as PtpException {
                log.e(ConnectionService.tag, "OpenSession 返回错误：\(Ptp.responseName(e.code)) (\(e.code))")
                let hint: String
                if e.code == Ptp.RESP_SESSION_ALREADY_OPEN || e.code == Ptp.RESP_DEVICE_BUSY {
                    hint = "下一步：相机会话正被其他应用占用。请彻底关闭 SnapBridge、尼康影速传；若仍失败，关闭再打开相机 Wi-Fi，必要时重启相机。"
                } else {
                    hint = "下一步：相机可能正在切换模式或忙。等相机指示灯停止闪烁后重试；若持续失败请重启相机 Wi-Fi。"
                }
                throw StepFailure(index: 4, message: "打开 PTP 会话失败（\(Ptp.responseName(e.code))）", hint: hint, fatal: false)
            }
            log.i(ConnectionService.tag, "OpenSession 成功")
            steps = updateStep(steps, 4, .ok, "PTP 会话已打开")
            publishSteps(reconnectAttempt, steps, workingConfig)
            try checkActive(gen)

            // Step 6: read camera + card info.
            steps = updateStep(steps, 5, .running, "正在读取相机与存储卡信息…")
            publishSteps(reconnectAttempt, steps, workingConfig)
            let device = try newClient.getDeviceInfo()
            log.i(ConnectionService.tag, "DeviceInfo：\(device.manufacturer) \(device.model) fw=\(device.deviceVersion) serial=\(device.serialNumber) ops=\(device.operationsSupported.count)")
            let standardIds = (try? newClient.getStorageIds()) ?? []
            var nikonIds: [Int64] = []
            if device.supportsOperation(Ptp.OP_NIKON_STORAGE_IDS) {
                nikonIds = (try? newClient.getNikonStorageIds()) ?? []
            }
            var allIds: [Int64] = []
            for id in nikonIds + standardIds where !allIds.contains(id) { allIds.append(id) }
            var infos: [PtpStorageInfo] = []
            for sid in allIds {
                if let info = try? newClient.getStorageInfo(sid) { infos.append(info) }
            }
            var cardIds = nikonIds.filter { id in infos.first(where: { $0.id == id })?.isSdram != true }
            if cardIds.isEmpty {
                cardIds = infos.filter { $0.isUsableCard && !$0.isSdram }.map { $0.id }
            }
            var seenCards = Set<Int64>()
            cardIds = cardIds.filter { seenCards.insert($0).inserted }
            if cardIds.isEmpty {
                throw StepFailure(index: 5, message: "没有找到可用的存储卡",
                                  hint: "下一步：确认相机里装有存储卡且已插好，等相机开机完成后再重试。", fatal: false)
            }
            try checkActive(gen)
            let rawName = "\(device.manufacturer) \(device.model)".trimmingCharacters(in: .whitespacesAndNewlines)
            let cameraName = rawName.isEmpty ? "NIKON Z 50II" : rawName
            let serialPart = device.serialNumber.isEmpty
                ? "default"
                : device.serialNumber.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
            let camKey = "z50ii-" + serialPart
            let cardTexts = infos.filter { cardIds.contains($0.id) }.map { si in
                String(format: "剩余 %.1fGB / %.1fGB",
                       Double(si.freeSpace) / 1024.0 / 1024.0 / 1024.0,
                       Double(si.maxCapacity) / 1024.0 / 1024.0 / 1024.0)
            }
            let cardSummary = cardTexts.isEmpty ? "\(cardIds.count) 张存储卡" : cardTexts.joined(separator: "；")
            log.i(ConnectionService.tag, "存储：ids=\(allIds) cardIds=\(cardIds) \(cardSummary)")
            steps = updateStep(steps, 5, .ok, "\(cameraName) · 固件 \(device.deviceVersion) · \(cardSummary)")
            try checkActive(gen)

            // Success: publish state atomically.
            let now = Int64(Date().timeIntervalSince1970 * 1000)
            lock.lock()
            activeClient = newClient
            activeConfig = workingConfig
            lastAttemptConfig = workingConfig
            lock.unlock()
            publishCamera(camKey, device: device, infos: infos)
            try? db.upsertCamera(CameraRecord(
                cameraKey: camKey, name: cameraName, lastHost: targetHost, lastPort: workingConfig.port,
                lastTopology: workingConfig.topology, lastConnectedAt: now
            ))
            settings.rememberSuccess(topology: workingConfig.topology, host: targetHost, port: workingConfig.port, ssid: workingConfig.ssid)
            let info = ConnectedInfo(
                cameraKey: camKey, cameraName: cameraName, host: targetHost, port: workingConfig.port,
                topology: workingConfig.topology, device: device, cardIds: cardIds, storageInfos: infos
            )
            publishState(.connected(info))
            log.i(ConnectionService.tag, "连接成功：\(cameraName) key=\(camKey) host=\(targetHost) topology=\(workingConfig.topology) cards=\(cardIds)")
            log.i(ConnectionService.tag, "步骤完成：\(steps.map { "\($0.title)=\($0.state.rawValue)" }.joined(separator: " | "))")
            maybeAutoPairSmartDevice(client: newClient, cameraKey: camKey)
            onConnected?(info)
            return .success
        } catch is CancelledError {
            client?.close()
            return .failure(message: "已取消", hint: "", fatal: true)
        } catch let e as StepFailure {
            let detail = "\(e.message)。\(e.hint)"
            let failedSteps = updateStep(steps, e.index, .failed, detail)
            log.e(ConnectionService.tag, "连接步骤 \(e.index + 1) 失败：\(e.message)")
            if let c = client {
                lock.lock()
                let isActive = activeClient === c
                lock.unlock()
                if !isActive { c.close() }
            }
            if reconnectAttempt > 0 { publishSteps(reconnectAttempt, failedSteps, workingConfig) }
            return .failure(message: e.message, hint: e.hint, fatal: e.fatal)
        } catch {
            let msg = "\(String(describing: type(of: error))): \(error.localizedDescription)"
            log.e(ConnectionService.tag, "连接异常", error)
            if let c = client {
                lock.lock()
                let isActive = activeClient === c
                lock.unlock()
                if !isActive { c.close() }
            }
            return .failure(
                message: "连接中断：\(msg)",
                hint: "下一步：确认相机仍处于 Wi-Fi 连接界面且电量充足，关闭 VPN 与其它相机应用后重试。",
                fatal: false
            )
        }
    }
}