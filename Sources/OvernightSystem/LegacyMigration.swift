import Foundation

/// Overnight used to be called Lidless. On first launch, copy Lidless's settings, phone
/// pairing and secrets across so nothing has to be set up again. The old copies are left
/// alone (the user can delete Lidless), and anything Overnight already has wins.
public struct LegacyMigration {
    public struct Report: Equatable, Sendable {
        public var movedSettings: Int
        public var movedSecrets: Int
        public var failedSecrets: [String] = []
        public var alreadyDone = false

        public init(movedSettings: Int, movedSecrets: Int, failedSecrets: [String] = [], alreadyDone: Bool = false) {
            self.movedSettings = movedSettings
            self.movedSecrets = movedSecrets
            self.failedSecrets = failedSecrets
            self.alreadyDone = alreadyDone
        }

        public static let alreadyDone = Report(movedSettings: 0, movedSecrets: 0, alreadyDone: true)
    }

    public static let oldDomain = "dev.lidless.app"
    public static let oldKeychainService = "dev.lidless.app"
    public static let keychainAccounts = ["telegram-bot-token", "ntfy-topic"]
    public static let settingKeys = ["settings", "allowLidClosedOnBattery", "phoneApprovalsWhenAway",
                                     "phoneChatID", "phoneBotUsername", "ntfyEnabled", "ntfyServer"]
    static let doneKey = "migratedFromLidless"

    private let old: UserDefaults?
    private let new: UserDefaults
    private let oldSecret: (String) -> SecretStore
    private let newSecret: (String) -> SecretStore

    public init(old: UserDefaults?, new: UserDefaults,
                oldSecret: @escaping (String) -> SecretStore, newSecret: @escaping (String) -> SecretStore) {
        self.old = old
        self.new = new
        self.oldSecret = oldSecret
        self.newSecret = newSecret
    }

    /// The real stores: Lidless's preferences and login-keychain items.
    public static func live(newKeychainService: String) -> LegacyMigration {
        LegacyMigration(old: UserDefaults(suiteName: oldDomain), new: .standard,
                        oldSecret: { KeychainStore(service: oldKeychainService, account: $0) },
                        newSecret: { KeychainStore(service: newKeychainService, account: $0) })
    }

    @discardableResult
    public func run() -> Report {
        guard !new.bool(forKey: Self.doneKey) else { return .alreadyDone }
        var report = Report(movedSettings: 0, movedSecrets: 0)

        if let old {
            for key in Self.settingKeys where new.object(forKey: key) == nil {
                guard let value = old.object(forKey: key) else { continue }
                new.set(value, forKey: key)
                report.movedSettings += 1
            }
        }
        for account in Self.keychainAccounts {
            guard let secret = try? oldSecret(account).read(), !secret.isEmpty else { continue }
            let target = newSecret(account)
            if let existing = try? target.read(), !existing.isEmpty { continue }
            do {
                try target.write(secret)
                report.movedSecrets += 1
            } catch {
                report.failedSecrets.append(account)
            }
        }
        // Try again next launch if a secret couldn't be saved.
        if report.failedSecrets.isEmpty { new.set(true, forKey: Self.doneKey) }
        return report
    }
}
