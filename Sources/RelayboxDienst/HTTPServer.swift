import Foundation
import RelayboxCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

#if !os(Windows)
/// The small HTTP/1.1 server of the dienst's web page (RF-61) – POSIX sockets, no package of others: one thread per
/// connection, at most 16 at the same time (the 17th gets 503 at once), 10 seconds to read a request, every connection
/// closed after one answer. What is read goes to the parser (`HTTPRequest.parse`), the answer comes from `handler`
/// (`DienstWeb.respond`). Sockets are never inherited by a started program (close-on-exec), a broken connection never
/// ends the program (no SIGPIPE: `SO_NOSIGPIPE`/`MSG_NOSIGNAL`, and `BrokenPipe.survive`). The only file of the dienst
/// with socket calls; the dienst isn't built for Windows.
public final class HTTPServer: @unchecked Sendable {
    public typealias Handler = @Sendable (_ parsed: Result<HTTPRequest, HTTPParseError>, _ peer: String) -> HTTPResponse
    /// Asked right after `accept`, before anything is read: nil lets the sender in, an answer turns it away at once
    /// (sent without reading, the connection closed without waiting – it takes no slot).
    public typealias Admit = @Sendable (_ peer: String) -> HTTPResponse?

    public static let maxConnections = 16
    public static let readTimeout: TimeInterval = 10

    public enum StartError: Error, Equatable {
        case address(String)
        case socket(String)

        public var sentence: String {
            switch self {
            case .address(let host): "„\(host)“ ist keine IP-Adresse."
            case .socket(let why): why
            }
        }
    }

    /// The port really bound (the one asked for, or a free one for 0).
    public let port: Int
    private let listenFD: Int32
    private let handler: Handler
    private let admit: Admit?
    private let lock = NSLock()
    private var stopped = false
    private var active = 0
    private let acceptThreadDone = DispatchSemaphore(value: 0)

    private init(listenFD: Int32, port: Int, admit: Admit?, handler: @escaping Handler) {
        self.listenFD = listenFD
        self.port = port
        self.admit = admit
        self.handler = handler
    }

    /// Binds `host:port` (an IP address; port 0: any free one), listens and answers on a thread of its own until `stop`.
    /// `admit` decides about a sender before its request is read (`DienstWeb.admit`: `ERLAUBTE_NETZE`).
    public static func start(host: String, port: Int, admit: Admit? = nil, handler: @escaping Handler) throws -> HTTPServer {
        guard let address = IPAddress(host) else { throw StartError.address(host) }
        BrokenPipe.survive()
        let family = address.isIPv4 ? AF_INET : AF_INET6
        #if canImport(Glibc)
        let fd = socket(family, Int32(SOCK_STREAM.rawValue) | Int32(SOCK_CLOEXEC.rawValue), 0)
        #else
        let fd = socket(family, SOCK_STREAM, 0)
        #endif
        guard fd >= 0 else { throw StartError.socket("Kein Socket: \(Self.errorText())") }
        #if canImport(Darwin)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        #endif
        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))

        let bound: Int32
        if address.isIPv4 {
            var addr = sockaddr_in()
            #if canImport(Darwin)
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            #endif
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = in_port_t(UInt16(port).bigEndian)
            withUnsafeMutableBytes(of: &addr.sin_addr) { raw in
                for (i, byte) in address.bytes.enumerated() { raw[i] = byte }
            }
            bound = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
            }
        } else {
            var addr = sockaddr_in6()
            #if canImport(Darwin)
            addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            #endif
            addr.sin6_family = sa_family_t(AF_INET6)
            addr.sin6_port = in_port_t(UInt16(port).bigEndian)
            withUnsafeMutableBytes(of: &addr.sin6_addr) { raw in
                for (i, byte) in address.bytes.enumerated() { raw[i] = byte }
            }
            bound = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) }
            }
        }
        guard bound == 0 else {
            let why = Self.errorText()
            close(fd)
            throw StartError.socket("\(address.isIPv4 ? address.description : "[\(address)]"):\(port) lässt sich nicht belegen: \(why)")
        }
        guard listen(fd, 32) == 0 else {
            let why = Self.errorText()
            close(fd)
            throw StartError.socket("Lauschen geht nicht: \(why)")
        }
        let server = HTTPServer(listenFD: fd, port: boundPort(fd) ?? port, admit: admit, handler: handler)
        let thread = Thread { server.acceptLoop() }
        thread.name = "rb-dienst-web"
        thread.start()
        return server
    }

    /// Stops listening (connections being answered finish on their own).
    public func stop() {
        lock.lock()
        let already = stopped
        stopped = true
        lock.unlock()
        guard !already else { return }
        acceptThreadDone.wait()
        close(listenFD)
    }

    private var isStopped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    private func acceptLoop() {
        defer { acceptThreadDone.signal() }
        while !isStopped {
            var waiting = pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0)
            let ready = poll(&waiting, 1, 250)
            guard ready > 0 else { continue }
            var storage = sockaddr_storage()
            var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let client = withUnsafeMutablePointer(to: &storage) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(listenFD, $0, &length) }
            }
            guard client >= 0 else { continue }
            // at once: a program started meanwhile must not keep the connection (`accept4` isn't visible from Swift
            // under Glibc)
            _ = fcntl(client, F_SETFD, FD_CLOEXEC)
            #if canImport(Darwin)
            var on: Int32 = 1
            _ = setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            #endif
            var timeout = timeval(tv_sec: Int(Self.readTimeout), tv_usec: 0)
            _ = setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
            let peer = Self.peerText(storage)
            if let refused = admit?(peer) {
                // a sender outside the allowed networks never holds a slot or the accept thread
                Self.send(client, refused.bytes)
                Self.closeNow(client)
                continue
            }

            lock.lock()
            let busy = active >= Self.maxConnections
            if !busy { active += 1 }
            lock.unlock()
            if busy {
                Self.send(client, HTTPResponse.plain(503, "Zu viele Anfragen gleichzeitig. Bitte gleich noch einmal.").bytes)
                Self.closeNow(client)
                continue
            }
            let connection = Thread { [self] in
                defer {
                    lock.lock()
                    active -= 1
                    lock.unlock()
                }
                answer(client, peer: peer)
            }
            connection.name = "rb-dienst-web-verbindung"
            connection.start()
        }
    }

    private func answer(_ fd: Int32, peer: String) {
        defer { Self.finish(fd) }
        guard let parsed = Self.read(fd) else {
            Self.send(fd, HTTPResponse.plain(408, "Die Anfrage kam nicht rechtzeitig an.").bytes)
            return
        }
        Self.send(fd, handler(parsed, peer).bytes)
    }

    /// Reads until the parser has a request or an error – nil when the 10 seconds ran out or the sender closed early.
    static func read(_ fd: Int32) -> Result<HTTPRequest, HTTPParseError>? {
        let deadline = Date().addingTimeInterval(readTimeout)
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        let most = HTTPRequest.maxHeaderBytes + HTTPRequest.maxBodyBytes + 8
        while true {
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else { return nil }
            var waiting = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&waiting, 1, Int32(max(1, min(left, 1) * 1000)))
            if ready < 0, errno != EINTR { return nil }
            guard ready > 0 else { continue }
            let count = recv(fd, &buffer, buffer.count, 0)
            if count < 0, errno == EINTR || errno == EAGAIN { continue }
            guard count > 0 else { return data.isEmpty ? nil : parsedOrNil(data) }
            data.append(contentsOf: buffer[0..<count])
            let parsed = HTTPRequest.parse(data)
            if case .failure(.incomplete) = parsed {
                if data.count > most { return .failure(.bodyTooLarge) }
                continue
            }
            return parsed
        }
    }

    private static func parsedOrNil(_ data: Data) -> Result<HTTPRequest, HTTPParseError>? {
        let parsed = HTTPRequest.parse(data)
        if case .failure(.incomplete) = parsed { return nil }
        return parsed
    }

    static func send(_ fd: Int32, _ data: Data) {
        let bytes = [UInt8](data)
        var sent = 0
        while sent < bytes.count {
            #if canImport(Glibc)
            let flags = Int32(MSG_NOSIGNAL)
            #else
            let flags: Int32 = 0
            #endif
            let n = bytes.withUnsafeBufferPointer { pointer in
                systemSend(fd, pointer.baseAddress! + sent, bytes.count - sent, flags)
            }
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return }
            sent += n
        }
    }

    /// Ends writing, takes what the other side still sends for a moment (so it gets the answer, not a reset), closes.
    static func finish(_ fd: Int32) {
        _ = shutdown(fd, Int32(SHUT_WR))
        var buffer = [UInt8](repeating: 0, count: 4096)
        let end = Date().addingTimeInterval(0.5)
        while Date() < end {
            var waiting = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, 100) > 0 else { break }
            guard recv(fd, &buffer, buffer.count, 0) > 0 else { break }
        }
        close(fd)
    }

    /// Ends writing and closes at once – for an answer sent without reading the request (the accept thread never waits).
    static func closeNow(_ fd: Int32) {
        _ = shutdown(fd, Int32(SHUT_WR))
        close(fd)
    }

    static func boundPort(_ fd: Int32) -> Int? {
        var storage = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let ok = withUnsafeMutablePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard ok == 0 else { return nil }
        switch Int32(storage.ss_family) {
        case AF_INET:
            return withUnsafePointer(to: &storage) {
                $0.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { Int(UInt16(bigEndian: $0.pointee.sin_port)) }
            }
        case AF_INET6:
            return withUnsafePointer(to: &storage) {
                $0.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { Int(UInt16(bigEndian: $0.pointee.sin6_port)) }
            }
        default:
            return nil
        }
    }

    /// The sender's address as text (`IPAddress`, an IPv4 address mapped into IPv6 as IPv4); `?` when unknown.
    static func peerText(_ storage: sockaddr_storage) -> String {
        var storage = storage
        switch Int32(storage.ss_family) {
        case AF_INET:
            let bytes = withUnsafePointer(to: &storage) {
                $0.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { pointer in
                    withUnsafeBytes(of: pointer.pointee.sin_addr) { Array($0) }
                }
            }
            return IPAddress(bytes: bytes)?.description ?? "?"
        case AF_INET6:
            let bytes = withUnsafePointer(to: &storage) {
                $0.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { pointer in
                    withUnsafeBytes(of: pointer.pointee.sin6_addr) { Array($0) }
                }
            }
            return IPAddress(bytes: bytes)?.description ?? "?"
        default:
            return "?"
        }
    }

    static func errorText() -> String { String(cString: strerror(errno)) }
}

/// `send` of the C library (the name `send` is taken by `HTTPServer.send`).
@inline(__always)
private func systemSend(_ fd: Int32, _ buffer: UnsafeRawPointer, _ count: Int, _ flags: Int32) -> Int {
    #if canImport(Glibc)
    return Glibc.send(fd, buffer, count, flags)
    #else
    return Darwin.send(fd, buffer, count, flags)
    #endif
}
#endif
