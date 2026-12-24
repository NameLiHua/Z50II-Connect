import Foundation

public enum CheckStatus: String {
    case ok = "OK"
    case warn = "WARN"
    case info = "INFO"
}

public struct DoctorCheck {
    public let title: String
    public let status: CheckStatus
    public let detail: String

    public init(title: String, status: CheckStatus, detail: String) {
        self.title = title
        self.status = status
        self.detail = detail
    }
}

/// Platform-neutral part of the connection doctor. iOS-only checks (permissions, system settings
/// shortcuts) live in the App target.
public enum ConnectionDoctorCore {
    public static func inspect(interfaces: [NetworkUtils.LocalV4], stateSummary: String) -> [DoctorCheck] {
        var checks: [DoctorCheck] = []
        checks.append(DoctorCheck(
            title: "本地网络权限",
            status: .info,
            detail: "首次连接时系统会弹出「允许访问本地网络」，请点允许；若曾拒绝，请到 设置 → 隐私与安全性 → 本地网络 打开 Z50II Connect。"
        ))
        if interfaces.isEmpty {
            checks.append(DoctorCheck(
                title: "本机局域网地址",
                status: .warn,
                detail: "没有找到可用的私有网段 IPv4 地址。热点模式请先在系统设置打开「个人热点」并让相机连上；相机热点模式请先在系统「无线局域网」加入相机 Wi-Fi。"
            ))
        } else {
            let text = interfaces.map { "\($0.iface)=\($0.address)（将扫描 \($0.prefix24).0/24）" }.joined(separator: "；")
            checks.append(DoctorCheck(title: "本机局域网地址", status: .info, detail: text))
        }
        checks.append(DoctorCheck(
            title: "后台运行",
            status: .info,
            detail: "iOS 版只在前台传输：切到后台连接会断开，回到 App 后自动重连并从断点续传。传输和即拍时请保持 App 在前台。"
        ))
        checks.append(DoctorCheck(title: "当前连接", status: .info, detail: stateSummary))
        checks.append(DoctorCheck(
            title: "可能占用相机的应用",
            status: .info,
            detail: "同一时间相机只允许一个 PTP 会话。请彻底关闭 SnapBridge、尼康影速传等应用；若相机停在“等待连接/已连接智能设备”页面，请在相机上取消之前的连接后重试。"
        ))
        return checks
    }

    public static func summary(checks: [DoctorCheck], extra: String = "", now: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var sb = "Z50II Connect 诊断摘要（\(f.string(from: now))）\n"
        for c in checks {
            sb += "[\(c.status.rawValue)] \(c.title): \(c.detail)\n"
        }
        if !extra.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            sb += "---- 连接过程 ----\n"
            sb += extra + "\n"
        }
        return sb
    }
}