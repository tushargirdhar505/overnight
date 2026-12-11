import Foundation
import Darwin

public enum UnixSocketError: Error, Equatable {
    /// macOS limits socket paths to 103 bytes.
    case pathTooLong
    /// Something that is not a socket already exists at the path. We never delete it.
    case pathOccupiedByNonSocket
    /// Another live server is already listening on this path.
    case addressInUse
    case system(call: String, errno: Int32)
}

// MARK: - Low-level helpers (POSIX sockets)

enum Socket {
    enum ReadResult: Equatable {
        case line(Data)
        case timedOut
        case closed
        case tooLarge
    }

    static func address(for path: String) throws -> sockaddr_un {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < capacity else { throw UnixSocketError.pathTooLong }  // room for the NUL
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes) }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return addr
    }

    static func withSockaddr<T>(_ addr: inout sockaddr_un,
                                _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }

    /// A new stream socket, prepared with `configure`.
    static func make() throws -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw UnixSocketError.system(call: "socket", errno: errno) }
        configure(fd)
        return fd
    }

    /// For every socket we create or accept:
    /// - SO_NOSIGPIPE: writing to a closed peer returns an error instead of sending
    ///   SIGPIPE, which would silently kill the whole process.
    /// - FD_CLOEXEC: launching any program briefly copies every descriptor without it
    ///   into the new process, so a "closed" listener could keep accepting connections.
    static func configure(_ fd: Int32) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }

    /// Connected socket, or nil if nothing is listening (missing file, stale file, bad path).
    static func connect(path: String) -> Int32? {
        guard var addr = try? address(for: path), let fd = try? make() else { return nil }
        let rc = withSockaddr(&addr) { Darwin.connect(fd, $0, $1) }
        guard rc == 0 else { Darwin.close(fd); return nil }
        return fd
    }

    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(fd, base + offset, raw.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += n
            }
            return true
        }
    }

    /// Reads until "\n" (not included in the result), the deadline, EOF, or the size cap.
    static func readLine(_ fd: Int32, deadline: ContinuousClock.Instant) -> ReadResult {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)

        while true {
            let remaining = deadline - .now
            guard remaining > .zero else { return .timedOut }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, milliseconds(remaining))
            if ready < 0 {
                if errno == EINTR { continue }
                return .closed
            }
            if ready == 0 { return .timedOut }

            let n = Darwin.read(fd, &chunk, chunk.count)
            if n < 0 {
                if errno == EINTR || errno == EAGAIN { continue }
                return .closed
            }
            if n == 0 { return .closed }

            buffer.append(contentsOf: chunk[0..<n])
            if let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                return .line(Data(buffer[buffer.startIndex..<newline]))
            }
            if buffer.count > BridgeProtocol.maxLineBytes { return .tooLarge }
        }
    }

    /// Rounds up so a tiny positive remainder never becomes "poll forever" (-1) or "don't wait" (0).
    private static func milliseconds(_ d: Duration) -> Int32 {
        let (seconds, attoseconds) = d.components
        let ms = seconds * 1000 + (attoseconds + 999_999_999_999_999) / 1_000_000_000_000_000
        return Int32(clamping: max(ms, 1))
    }
}

// MARK: - Server (lives in the menu bar app)

/// Listens on a Unix socket; one request line in, one response line out, per connection.
public final class UnixSocketServer: @unchecked Sendable {
    public typealias Handler = @Sendable (BridgeRequest) async -> BridgeResponse
    /// Line in (without "\n"), bytes out (including "\n"), or nil to hang up.
    typealias RawHandler = @Sendable (Data) async -> Data?

    public let path: String
    /// How long a client gets to send its request line.
    static let requestReadTimeout: Duration = .seconds(5)

    private let rawHandler: RawHandler
    private let lock = NSLock()
    private var running = false
    private var acceptLoopDone: DispatchSemaphore?

    public convenience init(path: String, handler: @escaping Handler) {
        self.init(path: path, rawHandler: { line in
            guard let request = try? BridgeProtocol.decodeRequest(line) else { return nil }
            return try? BridgeProtocol.encode(await handler(request))
        })
    }

    init(path: String, rawHandler: @escaping RawHandler) {
        self.path = path
        self.rawHandler = rawHandler
    }

    public func start() throws {
        var addr = try Socket.address(for: path)
        try clearStaleSocket()

        let fd = try Socket.make()
        let bound = Socket.withSockaddr(&addr) { Darwin.bind(fd, $0, $1) }
        guard bound == 0 else {
            let e = errno
            Darwin.close(fd)
            throw e == EADDRINUSE ? UnixSocketError.addressInUse : UnixSocketError.system(call: "bind", errno: e)
        }
        // Only the current user may connect. (The app also keeps the socket in a 0700 folder,
        // which closes the short gap between bind and chmod.)
        chmod(path, 0o600)
        guard Darwin.listen(fd, 64) == 0 else {
            let e = errno
            Darwin.close(fd)
            unlink(path)
            throw UnixSocketError.system(call: "listen", errno: e)
        }

        let done = DispatchSemaphore(value: 0)
        lock.withLock {
            running = true
            acceptLoopDone = done
        }
        let thread = Thread { [self] in
            acceptLoop(fd)
            Darwin.close(fd)  // only the accept thread closes the listener: no fd-reuse races
            done.signal()
        }
        thread.name = "overnight.socket.accept"
        thread.start()
    }

    /// Stops accepting, removes the socket file, and waits briefly for the listener to close.
    public func stop() {
        guard let done = markStopped() else { return }
        unlink(path)  // first, so new clients immediately see "app unavailable"
        _ = done.wait(timeout: .now() + 1)
    }

    /// Test hook: close the listener but leave the socket file behind, as a crash would.
    func abandonForTesting() {
        guard let done = markStopped() else { return }
        _ = done.wait(timeout: .now() + 1)
    }

    private func markStopped() -> DispatchSemaphore? {
        lock.withLock {
            guard running else { return nil }
            running = false
            defer { acceptLoopDone = nil }
            return acceptLoopDone
        }
    }

    private var isRunning: Bool { lock.withLock { running } }

    /// A leftover socket file with nothing listening is removed; anything else is refused.
    private func clearStaleSocket() throws {
        var info = stat()
        guard lstat(path, &info) == 0 else { return }  // nothing there
        guard (info.st_mode & S_IFMT) == S_IFSOCK else { throw UnixSocketError.pathOccupiedByNonSocket }
        // A crashed server's socket can briefly look alive: launching any program copies
        // descriptors into the new process for a few ms. A real server keeps answering,
        // so only give up if it still answers after ~200 ms.
        for attempt in 0..<10 {
            guard let fd = Socket.connect(path: path) else { break }
            Darwin.close(fd)
            if attempt == 9 { throw UnixSocketError.addressInUse }
            usleep(20_000)
        }
        unlink(path)
    }

    private func acceptLoop(_ listenFD: Int32) {
        while isRunning {
            // Wake up every 100 ms to notice stop().
            var pfd = pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0)
            guard poll(&pfd, 1, 100) > 0 else { continue }
            let client = Darwin.accept(listenFD, nil, nil)
            guard client >= 0 else { continue }
            Socket.configure(client)
            serve(client)
        }
    }

    private func serve(_ client: Int32) {
        let handler = rawHandler
        // Blocking read on its own thread; the (possibly long) handler runs as a Task,
        // so waiting minutes for a phone approval doesn't tie up a thread.
        Thread.detachNewThread {
            let deadline = ContinuousClock.now + UnixSocketServer.requestReadTimeout
            guard case .line(let line) = Socket.readLine(client, deadline: deadline) else {
                Darwin.close(client)
                return
            }
            Task {
                if let reply = await handler(line) { _ = Socket.writeAll(client, reply) }
                Darwin.close(client)
            }
        }
    }
}

// MARK: - Client (lives in overnight-bridge)

public enum BridgeClient {
    /// Sends one hook payload to the app and waits up to `timeout` for its decision.
    /// Never throws: every failure becomes an outcome that `HookOutput` turns into a safe pass-through.
    public static func send(payload: String, to path: String, timeout: Duration) -> BridgeOutcome {
        let deadline = ContinuousClock.now + timeout
        let id = UUID().uuidString
        guard let message = try? BridgeProtocol.encode(BridgeRequest(id: id, payload: payload)) else {
            return .protocolError
        }
        guard let fd = Socket.connect(path: path) else { return .appUnavailable }
        defer { Darwin.close(fd) }
        guard Socket.writeAll(fd, message) else { return .appUnavailable }

        switch Socket.readLine(fd, deadline: deadline) {
        case .timedOut:
            return .timedOut
        case .closed, .tooLarge:
            return .protocolError
        case .line(let line):
            guard let response = try? BridgeProtocol.decodeResponse(line), response.id == id else {
                return .protocolError
            }
            return .response(response)
        }
    }
}
