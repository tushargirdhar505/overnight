import Foundation
import OvernightCore

/// Names shared by the app and the root helper.
public enum HelperIdentity {
    public static let machServiceName = "tech.tushargirdhar.overnight.helper"
    public static let helperIdentifier = "tech.tushargirdhar.overnight.helper"
    public static let appIdentifier = "tech.tushargirdhar.overnight"
    public static let launchdPlistName = "tech.tushargirdhar.overnight.helper.plist"
}

/// The whole XPC surface: one method, opaque bytes. Messages are `HelperMessages` JSON,
/// so all parsing and validation lives in tested core code, not in XPC plumbing.
@objc public protocol OvernightHelperXPC {
    func send(_ request: Data, withReply reply: @escaping @Sendable (Data) -> Void)
}

// MARK: - Helper side

/// Accepts connections only from code that satisfies `clientRequirement` (our signed app).
/// macOS enforces the check: messages from anyone else never reach `handler`.
public final class HelperXPCServer: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    public typealias Handler = @Sendable (Data) -> Data

    private let listener: NSXPCListener
    private let clientRequirement: String
    private let handler: Handler
    private let lock = NSLock()
    private var connections: [ObjectIdentifier: NSXPCConnection] = [:]

    public init(listener: NSXPCListener, clientRequirement: String, handler: @escaping Handler) {
        self.listener = listener
        self.clientRequirement = clientRequirement
        self.handler = handler
        super.init()
        listener.delegate = self
    }

    public func resume() { listener.resume() }

    /// Drops every connected client (they reconnect on their next send).
    public func invalidateConnections() {
        let all = lock.withLock { Array(connections.values) }
        all.forEach { $0.invalidate() }
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.setCodeSigningRequirement(clientRequirement)
        connection.exportedInterface = NSXPCInterface(with: OvernightHelperXPC.self)
        connection.exportedObject = Exported(handler)
        let id = ObjectIdentifier(connection)
        connection.invalidationHandler = { [weak self] in
            guard let self else { return }
            _ = self.lock.withLock { self.connections.removeValue(forKey: id) }
        }
        lock.withLock { connections[id] = connection }
        connection.resume()
        return true
    }

    private final class Exported: NSObject, OvernightHelperXPC {
        let handler: Handler
        init(_ handler: @escaping Handler) { self.handler = handler }
        func send(_ request: Data, withReply reply: @escaping @Sendable (Data) -> Void) {
            reply(handler(request))
        }
    }
}

// MARK: - App side

public enum HelperClientError: Error, Equatable, Sendable {
    case timedOut
    /// Couldn't reach the helper, or one side's code-signing check failed.
    case connectionFailed
    case badReply
}

/// Talks to the helper. Only trusts a peer satisfying `serverRequirement` (our signed helper).
/// Reconnects lazily; calls `onDisconnect` whenever the link drops, so the app can re-send
/// its lease (the helper may have restarted and forgotten it).
public final class HelperXPCClient: @unchecked Sendable {
    private let serverRequirement: String
    private let onDisconnect: @Sendable () -> Void
    private let makeConnection: @Sendable () -> NSXPCConnection
    private let lock = NSLock()
    private var current: NSXPCConnection?

    public init(serverRequirement: String,
                onDisconnect: @escaping @Sendable () -> Void = {},
                makeConnection: @escaping @Sendable () -> NSXPCConnection) {
        self.serverRequirement = serverRequirement
        self.onDisconnect = onDisconnect
        self.makeConnection = makeConnection
    }

    /// The real thing: the root helper's Mach service, registered by launchd.
    public convenience init(serverRequirement: String, onDisconnect: @escaping @Sendable () -> Void = {}) {
        self.init(serverRequirement: serverRequirement, onDisconnect: onDisconnect) {
            NSXPCConnection(machServiceName: HelperIdentity.machServiceName, options: .privileged)
        }
    }

    deinit { current?.invalidate() }

    public func send(_ request: HelperRequest, timeout: Duration) async -> Result<HelperReply, HelperClientError> {
        guard let data = try? HelperMessages.encode(request) else { return .failure(.badReply) }
        let connection = connection()
        return await withCheckedContinuation { continuation in
            let once = Once(continuation)
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in
                once.resume(.failure(.connectionFailed))
            } as? OvernightHelperXPC
            guard let proxy else { return once.resume(.failure(.connectionFailed)) }
            proxy.send(data) { replyData in
                once.resume((try? HelperMessages.decodeReply(replyData)).map { .success($0) } ?? .failure(.badReply))
            }
            let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { once.resume(.failure(.timedOut)) }
        }
    }

    private func connection() -> NSXPCConnection {
        lock.withLock {
            if let current { return current }
            let connection = makeConnection()
            connection.remoteObjectInterface = NSXPCInterface(with: OvernightHelperXPC.self)
            connection.setCodeSigningRequirement(serverRequirement)
            let id = ObjectIdentifier(connection)
            let dropped: @Sendable () -> Void = { [weak self] in
                guard let self else { return }
                let stale = self.lock.withLock { () -> NSXPCConnection? in
                    guard let current = self.current, ObjectIdentifier(current) == id else { return nil }
                    self.current = nil
                    return current
                }
                stale?.invalidate()   // after an interruption, start clean on the next send
                self.onDisconnect()
            }
            connection.invalidationHandler = dropped
            connection.interruptionHandler = dropped
            connection.resume()
            current = connection
            return connection
        }
    }

    /// Resumes a continuation exactly once: reply, error and timeout all race to it.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Result<HelperReply, HelperClientError>, Never>?
        init(_ continuation: CheckedContinuation<Result<HelperReply, HelperClientError>, Never>) {
            self.continuation = continuation
        }
        func resume(_ result: Result<HelperReply, HelperClientError>) {
            lock.withLock { () -> CheckedContinuation<Result<HelperReply, HelperClientError>, Never>? in
                defer { continuation = nil }
                return continuation
            }?.resume(returning: result)
        }
    }
}
