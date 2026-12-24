import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Blocking BSD-socket channel with optional read timeout. Mirrors the blocking `java.net.Socket`
/// semantics the Kotlin PTP/IP client relies on (read timeout -> error, close unblocks readers).
public final class SocketChannel {
    private var fd: Int32 = -1
    private let stateLock = NSLock()
    private var _closed = false

    public init() {}

    public init(acceptedFD: Int32) {
        self.fd = acceptedFD
        configureTCP(acceptedFD)
    }

    deinit {
        if fd >= 0 { _ = Darwin.close(fd) }
    }

    public var isClosed: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _closed
    }

    private func configureTCP(_ fd: Int32) {
        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    private func setNonBlocking(_ nonBlocking: Bool) throws {
        let flags = fcntl(fd, F_GETFL, 0)
        if flags < 0 { throw PtpIOError("fcntl(F_GETFL) failed: errno \(errno)") }
        let newFlags = nonBlocking ? (flags | O_NONBLOCK) : (flags & ~O_NONBLOCK)
        if fcntl(fd, F_SETFL, newFlags) < 0 {
            throw PtpIOError("fcntl(F_SETFL) failed: errno \(errno)")
        }
    }

    /// Connects to `host:port`. `connectTimeoutMs` bounds the TCP handshake, `readTimeoutMs` the
    /// per-read timeout afterwards (0 = block forever).
    public func connect(host: String, port: Int, connectTimeoutMs: Int, readTimeoutMs: Int) throws {
        if fd >= 0 || isClosed { throw PtpIOError("Socket already used or closed") }
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        #if canImport(Darwin)
        hints.ai_socktype = SOCK_STREAM
        #else
        hints.ai_socktype = Int32(SOCK_STREAM.rawValue)
        #endif
        var res: UnsafeMutablePointer<addrinfo>?
        let portStr = String(port)
        let rc = getaddrinfo(host, portStr, &hints, &res)
        guard rc == 0, let first = res else {
            throw PtpIOError("Cannot resolve host \(host): \(String(cString: gai_strerror(rc)))")
        }
        defer { freeaddrinfo(res) }

        var lastErrno: Int32 = 0
        var connected = false
        var addr = first
        while true {
            let s = socket(addr.pointee.ai_family, addr.pointee.ai_socktype, addr.pointee.ai_protocol)
            if s < 0 {
                lastErrno = errno
            } else {
                configureTCP(s)
                do {
                    try setNonBlockingOn(s, true)
                    let cr = Darwin.connect(s, addr.pointee.ai_addr, addr.pointee.ai_addrlen)
                    if cr == 0 {
                        try setNonBlockingOn(s, false)
                        fd = s
                        configureTCP(s)
                        connected = true
                    } else if errno == EINPROGRESS {
                        if try waitWritable(s, timeoutMs: connectTimeoutMs) {
                            var soErr: Int32 = 0
                            var len = socklen_t(MemoryLayout<Int32>.size)
                            getsockopt(s, SOL_SOCKET, SO_ERROR, &soErr, &len)
                            if soErr == 0 {
                                try setNonBlockingOn(s, false)
                                fd = s
                                configureTCP(s)
                                connected = true
                            } else {
                                lastErrno = soErr
                                _ = Darwin.close(s)
                            }
                        } else {
                            lastErrno = ETIMEDOUT
                            _ = Darwin.close(s)
                        }
                    } else {
                        lastErrno = errno
                        _ = Darwin.close(s)
                    }
                } catch {
                    _ = Darwin.close(s)
                    throw error
                }
            }
            if connected { break }
            guard let next = addr.pointee.ai_next else { break }
            addr = next
        }
        guard connected else {
            throw PtpIOError("connect to \(host):\(port) failed: \(String(cString: strerror(lastErrno)))")
        }
        try setReadTimeout(ms: readTimeoutMs)
    }

    private func setNonBlockingOn(_ s: Int32, _ nonBlocking: Bool) throws {
        let flags = fcntl(s, F_GETFL, 0)
        if flags < 0 { throw PtpIOError("fcntl(F_GETFL) failed: errno \(errno)") }
        let newFlags = nonBlocking ? (flags | O_NONBLOCK) : (flags & ~O_NONBLOCK)
        if fcntl(s, F_SETFL, newFlags) < 0 { throw PtpIOError("fcntl(F_SETFL) failed: errno \(errno)") }
    }

    private func waitWritable(_ s: Int32, timeoutMs: Int) throws -> Bool {
        let deadline = Date().addingTimeInterval(Double(timeoutMs) / 1000.0)
        while true {
            var pfd = pollfd(fd: s, events: Int16(POLLOUT), revents: 0)
            let remainingMs = Int32(max(0, Int(deadline.timeIntervalSinceNow * 1000.0)))
            let pr = poll(&pfd, 1, remainingMs)
            if pr > 0 { return true }
            if pr == 0 { return false }
            if errno == EINTR { continue }
            throw PtpIOError("poll failed: errno \(errno)")
        }
    }

    /// Sets the per-read timeout in milliseconds; 0 restores blocking-forever.
    public func setReadTimeout(ms: Int) throws {
        guard fd >= 0 else { throw PtpIOError("Socket not connected") }
        var tv = timeval(tv_sec: ms / 1000, tv_usec: Int32((ms % 1000) * 1000))
        if setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size)) < 0 {
            throw PtpIOError("setsockopt(SO_RCVTIMEO) failed: errno \(errno)")
        }
    }

    public func readExact(_ n: Int) throws -> [UInt8] {
        if n == 0 { return [] }
        let f = fd
        if f < 0 { throw PtpIOError("Socket not connected") }
        var buf = [UInt8](repeating: 0, count: n)
        var got = 0
        while got < n {
            let r = buf.withUnsafeMutableBytes { raw -> Int in
                Darwin.recv(f, raw.baseAddress!.advanced(by: got), n - got, 0)
            }
            if r > 0 {
                got += r
            } else if r == 0 {
                throw PtpIOError("Socket closed by camera")
            } else {
                let e = errno
                if e == EINTR { continue }
                if e == EAGAIN || e == EWOULDBLOCK {
                    throw PtpIOError("Socket read timed out")
                }
                throw PtpIOError("Socket read failed: errno \(e)")
            }
        }
        return buf
    }

    public func writeAll(_ bytes: [UInt8]) throws {
        let f = fd
        if f < 0 { throw PtpIOError("Socket not connected") }
        let total = bytes.count
        var sent = 0
        while sent < total {
            let r = bytes.withUnsafeBytes { raw -> Int in
                Darwin.send(f, raw.baseAddress!.advanced(by: sent), total - sent, 0)
            }
            if r > 0 {
                sent += r
            } else if r == 0 {
                throw PtpIOError("Socket closed by peer")
            } else {
                let e = errno
                if e == EINTR { continue }
                if e == EAGAIN || e == EWOULDBLOCK {
                    var pfd = pollfd(fd: f, events: Int16(POLLOUT), revents: 0)
                    let pr = poll(&pfd, 1, 1000)
                    if pr <= 0 && errno != EINTR {
                        throw PtpIOError("Socket write timed out")
                    }
                    continue
                }
                throw PtpIOError("Socket write failed: errno \(e)")
            }
        }
    }

    public func close() {
        stateLock.lock()
        let f = fd
        _closed = true
        stateLock.unlock()
        if f >= 0 {
            // shutdown first so a blocked recv in another thread unblocks, then close.
            _ = shutdown(f, SHUT_RDWR)
            _ = Darwin.close(f)
            stateLock.lock()
            if fd == f { fd = -1 }
            stateLock.unlock()
        }
    }
}