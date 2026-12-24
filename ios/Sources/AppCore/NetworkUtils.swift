import Foundation
import Darwin
import PTPCore

public enum NetworkUtils {
    public struct LocalV4: Equatable {
        public let iface: String
        public let address: String
        public let prefix24: String

        public init(iface: String, address: String, prefix24: String) {
            self.iface = iface
            self.address = address
            self.prefix24 = prefix24
        }
    }

    private static let virtualPrefixes = ["rmnet", "ccmni", "pdp", "tun", "ppp", "dummy", "lo"]

    /// Non-loopback, up, private (site-local) IPv4 interfaces. Mirrors NetworkUtils.localIPv4Interfaces().
    public static func localIPv4Interfaces() -> [LocalV4] {
        var out: [LocalV4] = []
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return [] }
        defer { freeifaddrs(first) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            defer { ptr = p.pointee.ifa_next }
            guard let sa = p.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let flags = Int32(p.pointee.ifa_flags)
            if (flags & IFF_UP) == 0 || (flags & IFF_LOOPBACK) != 0 { continue }
            let name = String(cString: p.pointee.ifa_name)
            let lower = name.lowercased()
            if virtualPrefixes.contains(where: { lower.hasPrefix($0) }) { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let len = socklen_t(sa.pointee.sa_len)
            if getnameinfo(sa, len, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) != 0 { continue }
            let addr = String(cString: host)
            let parts = addr.split(separator: ".")
            guard parts.count == 4, let a = Int(parts[0]), let b = Int(parts[1]) else { continue }
            let siteLocal = (a == 10) || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168)
            if !siteLocal { continue }
            out.append(LocalV4(iface: name, address: addr, prefix24: parts.prefix(3).joined(separator: ".")))
        }
        return out
    }

    /// TCP connect probe with timeout. Returns true if the port accepted a connection.
    public static func portOpen(host: String, port: Int = 15740, timeoutMs: Int = 600) -> Bool {
        let ch = SocketChannel()
        do {
            try ch.connect(host: host, port: port, connectTimeoutMs: timeoutMs, readTimeoutMs: 0)
            ch.close()
            return true
        } catch {
            ch.close()
            return false
        }
    }

    /// First probe the cached camera IP, then scan /24 hosts on every private IPv4 interface with
    /// 64 concurrent workers plus the well-known 192.168.1.1 fallback.
    public static func discoverHotspotHosts(cachedHost: String?, port: Int = 15740, timeoutMs: Int = 450) -> [String] {
        let lock = NSLock()
        var found: [String] = []
        var seen = Set<String>()
        if let cached = cachedHost?.trimmingCharacters(in: .whitespacesAndNewlines), !cached.isEmpty {
            seen.insert(cached)
            if portOpen(host: cached, port: port, timeoutMs: timeoutMs) {
                found.append(cached)
            }
        }
        var candidates: [String] = []
        for iface in localIPv4Interfaces() {
            for last in 1...254 {
                let ip = "\(iface.prefix24).\(last)"
                if ip == iface.address { continue }
                if seen.insert(ip).inserted { candidates.append(ip) }
            }
        }
        for common in ["192.168.1.1"] where seen.insert(common).inserted {
            candidates.append(common)
        }
        let sem = DispatchSemaphore(value: 64)
        let group = DispatchGroup()
        let queue = DispatchQueue(label: "z50ii.host-scan", attributes: .concurrent)
        for ip in candidates {
            sem.wait()
            group.enter()
            queue.async {
                let open = NetworkUtils.portOpen(host: ip, port: port, timeoutMs: timeoutMs)
                if open {
                    lock.lock()
                    if !found.contains(ip) { found.append(ip) }
                    lock.unlock()
                }
                sem.signal()
                group.leave()
            }
        }
        group.wait()
        return found
    }
}