import Foundation
import Testing
import OvernightCore
import OvernightTestSupport
@testable import OvernightSystem

@Suite("Moving over from Lidless")
struct LegacyMigrationTests {
    private func fresh() -> UserDefaults {
        let name = "overnight-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    final class Rig {
        let old: UserDefaults
        let new: UserDefaults
        var oldSecrets: [String: MemorySecretStore] = [:]
        var newSecrets: [String: MemorySecretStore] = [:]
        init(old: UserDefaults, new: UserDefaults) {
            self.old = old; self.new = new
            for account in LegacyMigration.keychainAccounts {
                oldSecrets[account] = MemorySecretStore(); newSecrets[account] = MemorySecretStore()
            }
        }
        var migration: LegacyMigration {
            LegacyMigration(old: old, new: new,
                            oldSecret: { [oldSecrets] in oldSecrets[$0]! },
                            newSecret: { [newSecrets] in newSecrets[$0]! })
        }
    }

    @Test("Settings, pairing and secrets are copied once; the old copies are left alone")
    func copies() throws {
        let rig = Rig(old: fresh(), new: fresh())
        rig.old.set(Data("{\"stallMinutes\":40}".utf8), forKey: "settings")
        rig.old.set(NSNumber(value: Int64(4242)), forKey: "phoneChatID")
        rig.old.set("MyBot", forKey: "phoneBotUsername")
        rig.old.set(false, forKey: "phoneApprovalsWhenAway")
        rig.old.set(true, forKey: "ntfyEnabled")
        try rig.oldSecrets["telegram-bot-token"]!.write("123:abc")
        try rig.oldSecrets["ntfy-topic"]!.write("overnight-topic")

        let report = rig.migration.run()
        #expect(report.movedSettings >= 5)
        #expect(report.movedSecrets == 2)
        #expect(rig.new.data(forKey: "settings") == Data("{\"stallMinutes\":40}".utf8))
        #expect((rig.new.object(forKey: "phoneChatID") as? NSNumber)?.int64Value == 4242)
        #expect(rig.new.string(forKey: "phoneBotUsername") == "MyBot")
        #expect(rig.new.object(forKey: "phoneApprovalsWhenAway") as? Bool == false)
        #expect(rig.newSecrets["telegram-bot-token"]!.stored == "123:abc")
        #expect(rig.newSecrets["ntfy-topic"]!.stored == "overnight-topic")
        #expect(rig.oldSecrets["telegram-bot-token"]!.stored == "123:abc")
        #expect(rig.old.string(forKey: "phoneBotUsername") == "MyBot")
    }

    @Test("It runs only once")
    func once() throws {
        let rig = Rig(old: fresh(), new: fresh())
        rig.old.set("MyBot", forKey: "phoneBotUsername")
        _ = rig.migration.run()
        rig.new.removeObject(forKey: "phoneBotUsername")
        #expect(rig.migration.run() == .alreadyDone)
        #expect(rig.new.string(forKey: "phoneBotUsername") == nil)
    }

    @Test("Anything Overnight already has wins over the old value")
    func newerWins() throws {
        let rig = Rig(old: fresh(), new: fresh())
        rig.old.set("OldBot", forKey: "phoneBotUsername")
        rig.new.set("NewBot", forKey: "phoneBotUsername")
        try rig.oldSecrets["telegram-bot-token"]!.write("old")
        try rig.newSecrets["telegram-bot-token"]!.write("new")
        _ = rig.migration.run()
        #expect(rig.new.string(forKey: "phoneBotUsername") == "NewBot")
        #expect(rig.newSecrets["telegram-bot-token"]!.stored == "new")
    }

    @Test("Nothing from Lidless: nothing copied, and marked done")
    func nothing() {
        let rig = Rig(old: fresh(), new: fresh())
        let report = rig.migration.run()
        #expect(report == LegacyMigration.Report(movedSettings: 0, movedSecrets: 0))
        #expect(rig.migration.run() == .alreadyDone)
    }

    @Test("A secret that can't be saved is reported, and the move is tried again next launch")
    func failedSecret() throws {
        let rig = Rig(old: fresh(), new: fresh())
        try rig.oldSecrets["telegram-bot-token"]!.write("123:abc")
        rig.newSecrets["telegram-bot-token"]!.failWrites = true
        let report = rig.migration.run()
        #expect(report.failedSecrets == ["telegram-bot-token"])
        rig.newSecrets["telegram-bot-token"]!.failWrites = false
        #expect(rig.migration.run().movedSecrets == 1)
        #expect(rig.newSecrets["telegram-bot-token"]!.stored == "123:abc")
    }

    @Test("The old settings domain and keychain service are Lidless's")
    func names() {
        #expect(LegacyMigration.oldDomain == "dev.lidless.app")
        #expect(LegacyMigration.oldKeychainService == "dev.lidless.app")
        #expect(Set(LegacyMigration.keychainAccounts) == ["telegram-bot-token", "ntfy-topic"])
    }
}
