import Darwin
import Foundation

/// Minimal blocking Unix-domain stream sockets, shared by the helper CLI and the app.
/// Lines are newline-terminated; every read has a deadline so nothing hangs forever.
public struct UnixSocket: Sendable {
    public let fd: Int32

    public enum Failure: Error, Equatable {
        case pathTooLong
        case system(String, Int32)
        case timedOut
        case closed
        case tooLong
        /// Another process is already listening on this path.
        case inUse
    }

    public init(fd: Int32) { self.fd = fd }

    // MARK: Client

    public static func connect(to path: String) throws -> UnixSocket {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.system("socket", errno) }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var address = try makeAddress(path)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let code = errno
            Darwin.close(fd)
            throw Failure.system("connect", code)
        }
        return UnixSocket(fd: fd)
    }

    // MARK: Server

    /// Binds and listens, replacing a stale socket file — but never a live one (another copy of
    /// the app is serving it). The parent folder is created with mode 0700. Non-blocking accept.
    public static func listen(at path: String, backlog: Int32 = 32) throws -> UnixSocket {
        let folder = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        chmod(folder, 0o700)
        if let live = try? connect(to: path) {
            live.close()
            throw Failure.inUse
        }
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.system("socket", errno) }
        var address = try makeAddress(path)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            let code = errno
            Darwin.close(fd)
            throw Failure.system("bind", code)
        }
        chmod(path, 0o600)
        guard Darwin.listen(fd, backlog) == 0 else {
            let code = errno
            Darwin.close(fd)
            throw Failure.system("listen", code)
        }
        // A client that gives up between "readable" and accept() mustn't stall the loop.
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        return UnixSocket(fd: fd)
    }

    public func accept() -> UnixSocket? {
        let client = Darwin.accept(fd, nil, nil)
        guard client >= 0 else { return nil }
        // Accepted sockets inherit the listener's O_NONBLOCK on BSD; clients use blocking I/O.
        _ = fcntl(client, F_SETFL, fcntl(client, F_GETFL) & ~O_NONBLOCK)
        var noSigPipe: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        return UnixSocket(fd: client)
    }

    /// The connecting process's user id (only this user's processes are served).
    public func peerUID() -> uid_t? {
        var uid: uid_t = 0
        var gid: gid_t = 0
        return getpeereid(fd, &uid, &gid) == 0 ? uid : nil
    }

    // MARK: I/O

    public func write(_ data: Data) throws {
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw Failure.system("write", errno)
                }
                offset += written
            }
        }
    }

    /// Reads up to and including the next newline. `timeout` nil waits forever.
    public func readLine(timeout: TimeInterval?, maxBytes: Int = HookProtocol.maxLineBytes) throws -> Data {
        var line = Data()
        let deadline = timeout.map { Date().addingTimeInterval($0) }
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            if let deadline {
                let remaining = deadline.timeIntervalSinceNow
                guard remaining > 0 else { throw Failure.timedOut }
                var poller = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                let ready = poll(&poller, 1, Int32(min(remaining * 1000, Double(Int32.max))))
                if ready == 0 { throw Failure.timedOut }
                if ready < 0 {
                    if errno == EINTR { continue }
                    throw Failure.system("poll", errno)
                }
            }
            // Peek first, then consume only up to the newline: a second line (the reply right
            // after an ack) must stay in the socket for the next read.
            let peeked = recv(fd, &chunk, chunk.count, MSG_PEEK)
            if peeked < 0 {
                if errno == EINTR { continue }
                throw Failure.system("read", errno)
            }
            if peeked == 0 { throw Failure.closed }
            let newline = chunk[0..<peeked].firstIndex(of: 0x0A)
            let wanted = newline.map { $0 + 1 } ?? peeked
            let count = read(fd, &chunk, wanted)
            if count < 0 {
                if errno == EINTR { continue }
                throw Failure.system("read", errno)
            }
            if count == 0 { throw Failure.closed }
            if count == wanted, newline != nil {
                line.append(contentsOf: chunk[0..<count])
                return line
            }
            line.append(contentsOf: chunk[0..<count])
            if line.count > maxBytes { throw Failure.tooLong }
        }
    }

    public func close() { Darwin.close(fd) }

    private static func makeAddress(_ path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else { throw Failure.pathTooLong }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return address
    }
}

/// The helper side of one hook call: send the envelope, wait for the reply if blocking.
/// Any failure (Isla not running, timeout, garbage) yields nil, meaning "pass through".
public enum HookClient {
    public static func send(_ envelope: HookEnvelope, socketPath: String, timeout: TimeInterval) -> HookReply? {
        guard let socket = try? UnixSocket.connect(to: socketPath) else { return nil }
        defer { socket.close() }
        guard let line = try? HookProtocol.encodeLine(envelope), (try? socket.write(line)) != nil else { return nil }
        guard envelope.blocking else { return nil }
        let started = Date()
        // Wait briefly for the ack; without it Isla is stuck or gone, so don't hold the agent.
        guard var replyLine = try? socket.readLine(timeout: min(HookProtocol.ackTimeout, timeout)) else { return nil }
        if replyLine == HookProtocol.ackLine {
            let remaining = timeout - Date().timeIntervalSince(started)
            guard remaining > 0, let line = try? socket.readLine(timeout: remaining) else { return nil }
            replyLine = line
        }
        guard let reply = try? HookProtocol.decodeLine(HookReply.self, from: replyLine),
              reply.id == envelope.id else { return nil }
        return reply
    }
}
