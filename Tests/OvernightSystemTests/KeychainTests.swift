import Foundation
import Security
import Testing
@testable import OvernightSystem

@Suite("Integration: Keychain secret store (real login keychain)", .serialized)
struct KeychainTests {
    /// A throwaway item name, so tests never touch Overnight's real token.
    private func store() -> KeychainStore {
        KeychainStore(service: "tech.tushargirdhar.overnight.test.\(UUID().uuidString)", account: "telegram-bot-token")
    }

    @Test("Nothing is stored at first")
    func empty() throws {
        #expect(try store().read() == nil)
    }

    @Test("A secret can be saved, replaced, read and deleted")
    func roundTrip() throws {
        let s = store()
        defer { try? s.delete() }
        try s.write("first")
        #expect(try s.read() == "first")
        try s.write("second")
        #expect(try s.read() == "second")
        try s.delete()
        #expect(try s.read() == nil)
        try s.delete()  // deleting nothing is fine
    }

    @Test("Saved secrets go in the login keychain and are not marked for iCloud sync")
    func notSynced() throws {
        let s = store()
        defer { try? s.delete() }
        try s.write("x")
        var result: CFTypeRef?
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: s.service,
                                      kSecAttrAccount: s.account, kSecReturnAttributes: true,
                                      kSecAttrSynchronizable: kSecAttrSynchronizableAny]
        #expect(SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess)
        let attributes = try #require(result as? [String: Any])
        #expect((attributes[kSecAttrSynchronizable as String] as? Bool ?? false) == false)
        #expect(attributes[kSecAttrLabel as String] as? String == "Overnight: Telegram bot token")
    }
}

@Suite("Integration: user activity (real system)")
struct UserActivityTests {
    @Test("Idle time is read from the HID system and matches ioreg")
    func idle() throws {
        let ours = try #require(UserActivity.idleSeconds())
        let ioreg = try ProcessRunner().run("/usr/sbin/ioreg", ["-c", "IOHIDSystem", "-d", "4"], timeout: .seconds(5)).stdout
        let line = try #require(ioreg.split(separator: "\n").first { $0.contains("\"HIDIdleTime\"") })
        let nanos = try #require(Double(line.split(separator: "=").last!.trimmingCharacters(in: .whitespaces)))
        #expect(abs(ours - nanos / 1e9) < 2)
        #expect(ours >= 0)
    }

    @Test("Nanoseconds become seconds")
    func conversion() {
        #expect(UserActivity.seconds(fromNanoseconds: 2_500_000_000) == 2.5)
    }

    @Test("Screen lock is read from the login session")
    func locked() {
        // Tests run while someone is using the Mac, so the screen isn't locked.
        #expect(UserActivity.screenLocked() == false)
    }
}
