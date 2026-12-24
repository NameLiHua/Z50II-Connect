import Foundation
import XCTest
@testable import AppCore

func makeTempDirectory(_ name: String = "appcore") -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("z50ii-\(name)-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func makeDefaults() -> (UserDefaults, String) {
    let suite = "z50ii-tests-\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return (defaults, suite)
}

@discardableResult
func waitUntil(_ timeout: TimeInterval = 8, description: String = "condition", file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }
    XCTFail("waitUntil timed out: \(description)", file: file, line: line)
    return false
}

func isConnected(_ state: ConnectionState) -> Bool {
    if case .connected = state { return true }
    return false
}

func isFailed(_ state: ConnectionState) -> Bool {
    if case .failed = state { return true }
    return false
}

func isReconnecting(_ state: ConnectionState) -> Bool {
    if case .reconnecting = state { return true }
    return false
}

func isPreparing(_ state: ConnectionState) -> Bool {
    if case .preparing = state { return true }
    return false
}