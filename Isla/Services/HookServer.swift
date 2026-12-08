import Foundation
import IslaCore
import os

/// Listens on Isla's private socket for calls from `isla-cli hook`, the command every agent runs
/// as its hook. Non-blocking events are just reported; blocking ones (permission requests,
/// questions) hold their connection open until `HookResponder.reply` answers them.
@MainActor
final class HookServer {
    /// A hook call arrived. The responder is non-nil for blocking calls and must be answered
    /// (or passed through) exactly once.
    var onEvent: ((HookEnvelope, HookResponder?) -> Void)?
    /// A blocking call's helper went away before we answered (the person answered in the
    /// terminal, the agent timed out or was interrupted).
    var onAbandoned: ((String) -> Void)?

    private var listener: UnixSocket?
    private var acceptSource: DispatchSourceRead?
    private let queue = DispatchQueue(label: "com.feli24a.isla.hooks", attributes: .concurrent)
    private static let log = Logger(subsystem: "com.feli24a.isla", category: "hooks")

    func start() {
        guard listener == nil else { return }
        let path = IslaPaths.socket().path
        let listener: UnixSocket
        do {
            listener = try UnixSocket.listen(at: path)
        } catch {
            Self.log.error("hook socket unavailable: \(String(describing: error), privacy: .public)")
            return
        }
        self.listener = listener
        let source = DispatchSource.makeReadSource(fileDescriptor: listener.fd, queue: queue)
        source.setEventHandler { [weak self] in
            guard let client = listener.accept() else { return }
            self?.queue.async { [weak self] in self?.receive(client) }
        }
        source.setCancelHandler { listener.close() }
        source.resume()
        acceptSource = source
    }

    func stop() {
        guard listener != nil else { return }
        acceptSource?.cancel()
        acceptSource = nil
        listener = nil
        // Only the copy that bound the socket removes it (a newer Isla may own it by now).
        unlink(IslaPaths.socket().path)
    }

    /// Runs on the background queue: read one envelope, then hand it to the main actor.
    nonisolated private func receive(_ client: UnixSocket) {
        guard client.peerUID() == getuid(),
              let line = try? client.readLine(timeout: 5),
              let envelope = try? HookProtocol.decodeLine(HookEnvelope.self, from: line),
              envelope.v == HookProtocol.version else {
            client.close()
            return
        }
        guard envelope.blocking else {
            client.close()
            Task { @MainActor [weak self] in self?.onEvent?(envelope, nil) }
            return
        }
        let responder = HookResponder(socket: client, id: envelope.id, queue: queue) { [weak self] id in
            Task { @MainActor in self?.onAbandoned?(id) }
        }
        Task { @MainActor [weak self] in
            guard let self, let onEvent else {
                responder.passThrough()
                return
            }
            // Proof the main thread is alive and holding the call; the helper waits for it.
            responder.acknowledge()
            onEvent(envelope, responder)
        }
    }
}

/// The open connection of a blocking hook call. Thread-safe; only the first reply counts.
final class HookResponder: @unchecked Sendable {
    let id: String
    private let socket: UnixSocket
    private let lock = NSLock()
    private var finished = false
    private var hangupSource: DispatchSourceRead?

    init(socket: UnixSocket, id: String, queue: DispatchQueue, onHangup: @escaping @Sendable (String) -> Void) {
        self.socket = socket
        self.id = id
        // The helper never writes again, so the socket becoming readable means it hung up.
        let source = DispatchSource.makeReadSource(fileDescriptor: socket.fd, queue: queue)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            var bytes = [UInt8](repeating: 0, count: 512)
            let count = recv(socket.fd, &bytes, bytes.count, 0)
            // Unexpected bytes are drained (so this doesn't fire forever); EOF or an error is a hangup.
            guard count <= 0 else { return }
            if self.finish() { onHangup(id) }
        }
        source.setCancelHandler { socket.close() }
        hangupSource = source
        source.resume()
    }

    var isFinished: Bool {
        lock.lock(); defer { lock.unlock() }
        return finished
    }

    func reply(_ reply: HookReply) {
        guard let line = try? HookProtocol.encodeLine(reply) else { return }
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        lock.unlock()
        try? socket.write(line)
        hangupSource?.cancel()
    }

    /// Tells the helper the call was taken; sent before any reply, never after.
    func acknowledge() {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        try? socket.write(HookProtocol.ackLine)
    }

    /// Let the agent carry on as if Isla weren't there (its own prompt shows).
    func passThrough() { reply(.passThrough(id: id)) }

    /// Marks finished without writing; true if this call did it.
    private func finish() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return false }
        finished = true
        hangupSource?.cancel()
        return true
    }

    deinit { hangupSource?.cancel() }
}
