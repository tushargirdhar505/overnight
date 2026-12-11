import Foundation
import OvernightCore

/// Somewhere alerts go. Best effort: sending never throws.
public protocol AlertSending: Sendable {
    func send(_ alert: Alert) async
}

extension PhoneLink: AlertSending {
    public func send(_ alert: Alert) async {
        await notify(alert.telegramText)
    }
}

/// Posts alerts to an ntfy topic.
public struct NtfyClient: AlertSending {
    public enum Failure: Error, Equatable {
        case rejected(String)
        case network
    }

    public let server: URL
    public let topic: String
    private let http: HTTPPosting

    public init?(server: URL, topic: String, http: HTTPPosting = URLSessionPoster()) {
        guard Ntfy.isValidTopic(topic) else { return nil }
        self.server = server
        self.topic = topic
        self.http = http
    }

    /// For "Send test": reports what went wrong.
    public func publish(_ alert: Alert) async throws {
        guard let request = Ntfy.publish(server: server, topic: topic, alert: alert) else { throw Failure.rejected("bad topic") }
        let data: Data
        do {
            data = try await http.post(request.url, body: request.body, timeout: .seconds(15))
        } catch {
            throw Failure.network
        }
        // Success replies are the message as JSON; errors have an "error" field.
        if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let error = json["error"] as? String {
            throw Failure.rejected(error)
        }
    }

    public func send(_ alert: Alert) async {
        do {
            try await publish(alert)
            Log.phone.info("ntfy alert sent")
        } catch {
            Log.phone.error("ntfy alert not sent: \(String(describing: error), privacy: .public)")
        }
    }
}

/// Sends each alert to Telegram (always) and an optional extra channel (ntfy).
public final class AlertRouter: AlertSending, @unchecked Sendable {
    private let lock = NSLock()
    private let channels: [AlertSending]
    private var extra: AlertSending?

    public init(channels: [AlertSending]) {
        self.channels = channels
    }

    public func setExtra(_ channel: AlertSending?) {
        lock.withLock { extra = channel }
    }

    public func send(_ alert: Alert) async {
        let all = channels + (lock.withLock { extra }.map { [$0] } ?? [])
        await withTaskGroup(of: Void.self) { group in
            for channel in all { group.addTask { await channel.send(alert) } }
        }
    }
}

extension NtfyClient: Equatable {
    public static func == (a: NtfyClient, b: NtfyClient) -> Bool { a.server == b.server && a.topic == b.topic }
}

/// Turns the settings in the Phone window into an ntfy client (or a reason it can't be one).
public enum NtfySetup {
    public enum Problem: Error, Equatable {
        case badServer, badTopic

        public var message: String {
            switch self {
            case .badServer: "Use an https:// server address (or leave it empty for ntfy.sh)."
            case .badTopic: "Topics are letters, digits, - and _ (up to 64)."
            }
        }
    }

    public static func client(enabled: Bool, server: String, topic: String,
                              http: HTTPPosting = URLSessionPoster()) -> Result<NtfyClient?, Problem> {
        guard enabled else { return .success(nil) }
        let trimmed = server.trimmingCharacters(in: .whitespaces)
        guard let url = trimmed.isEmpty ? Ntfy.defaultServer : Ntfy.server(trimmed) else { return .failure(.badServer) }
        guard let client = NtfyClient(server: url, topic: topic, http: http) else { return .failure(.badTopic) }
        return .success(client)
    }
}
