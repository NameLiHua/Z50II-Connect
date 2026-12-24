import XCTest
import PTPCore
@testable import AppCore

final class NetworkUtilsTests: XCTestCase {
    func testPortOpenAgainstDemoServer() throws {
        let server = try DemoPtpServer(initialObjects: 2).start()
        defer { server.close() }
        XCTAssertTrue(NetworkUtils.portOpen(host: "127.0.0.1", port: server.port, timeoutMs: 800))
    }

    func testPortOpenReturnsFalseWhenClosed() throws {
        let server = try DemoPtpServer(initialObjects: 0)
        let port = server.port
        server.close()
        XCTAssertFalse(NetworkUtils.portOpen(host: "127.0.0.1", port: port, timeoutMs: 400))
    }

    func testLocalInterfacesAreSanitised() {
        let interfaces = NetworkUtils.localIPv4Interfaces()
        for i in interfaces {
            XCTAssertFalse(i.address.hasPrefix("127."))
            XCTAssertFalse(i.iface.lowercased().hasPrefix("lo"))
            let parts = i.address.split(separator: ".")
            XCTAssertEqual(parts.count, 4)
            XCTAssertEqual(parts.prefix(3).joined(separator: "."), i.prefix24)
        }
    }

    func testDoctorCoreChecks() {
        let empty = ConnectionDoctorCore.inspect(interfaces: [], stateSummary: "未连接")
        XCTAssertTrue(empty.contains { $0.status == .warn && $0.title == "本机局域网地址" })
        let withIface = ConnectionDoctorCore.inspect(
            interfaces: [NetworkUtils.LocalV4(iface: "en0", address: "192.168.43.10", prefix24: "192.168.43")],
            stateSummary: "当前状态：未连接。请先按连接页的步骤操作。"
        )
        XCTAssertTrue(withIface.contains { $0.detail.contains("en0=192.168.43.10（将扫描 192.168.43.0/24）") })
        let text = ConnectionDoctorCore.summary(checks: withIface, extra: "log-line", now: Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertTrue(text.hasPrefix("Z50II Connect 诊断摘要（"))
        XCTAssertTrue(text.contains("[INFO] 本机局域网地址: en0=192.168.43.10"))
        XCTAssertTrue(text.contains("---- 连接过程 ----\nlog-line"))
    }
}