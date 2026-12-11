import Foundation
import Testing
import OvernightCore
import OvernightTestSupport
@testable import OvernightSystem

extension MemorySecretStore: SecretStore {}

@Suite("Phone setup")
struct PhoneSetupTests {
    final class Rig: @unchecked Sendable {
        let store = MemorySecretStore()
        let http = FakeHTTP()
        let pairings = Locked<[Int64?]>([])
        let link: PhoneLink
        let setup: PhoneSetup

        init(paired: Bool = false) {
            let pairings = self.pairings, http = self.http
            link = PhoneLink(bot: paired ? FakeBot() : nil, chatID: paired ? 42 : nil, now: { .now },
                             statusText: { "" }, setPaused: { _ in },
                             onPairingChange: { id in pairings.update { $0.append(id) } })
            setup = PhoneSetup(store: store, link: link, makeBot: { try TelegramBot(token: $0, http: http) })
        }
    }

    @Test("A good token is checked with Telegram, saved, and pairing starts")
    func connect() async throws {
        let rig = Rig()
        rig.http.reply(#"{"ok":true,"result":{"id":1,"is_bot":true,"username":"my_overnight_bot"}}"#)
        let result = try await rig.setup.connect(token: "  \(testBotToken)\n").get()
        #expect(result.username == "my_overnight_bot")
        #expect(result.code.count == 8)
        #expect(await rig.link.pairingCode == result.code)
        #expect(await rig.link.hasBot)
        #expect(rig.store.stored == testBotToken, "saved without the stray spaces")
        #expect(result.link.absoluteString == "https://t.me/my_overnight_bot?start=\(result.code)")
    }

    @Test("A token in the wrong format is refused without asking Telegram")
    func badFormat() async {
        let rig = Rig()
        #expect(await rig.setup.connect(token: "hello").failure == .badFormat)
        #expect(rig.http.calls.isEmpty)
        #expect(rig.store.stored == nil)
    }

    @Test("A token Telegram rejects is not saved")
    func rejected() async {
        let rig = Rig()
        rig.http.reply(#"{"ok":false,"error_code":401,"description":"Unauthorized"}"#)
        #expect(await rig.setup.connect(token: testBotToken).failure == .rejected)
        #expect(rig.store.stored == nil)
        #expect(await !rig.link.hasBot)
    }

    @Test("No internet is reported as such, and nothing is saved")
    func offline() async {
        let rig = Rig()
        rig.http.fail(URLError(.notConnectedToInternet))
        #expect(await rig.setup.connect(token: testBotToken).failure == .network)
        #expect(rig.store.stored == nil)
    }

    @Test("If the Keychain refuses, the bot isn't used")
    func keychainFails() async {
        let rig = Rig()
        rig.store.failWrites = true
        rig.http.reply(#"{"ok":true,"result":{"username":"b"}}"#)
        #expect(await rig.setup.connect(token: testBotToken).failure == .keychain)
        #expect(await !rig.link.hasBot)
    }

    @Test("Disconnecting forgets the chat, deletes the token and drops the bot")
    func disconnect() async throws {
        let rig = Rig(paired: true)
        try rig.store.write(testBotToken)
        await rig.setup.disconnect()
        #expect(rig.store.stored == nil)
        #expect(await rig.link.pairedChatID == nil)
        #expect(await !rig.link.hasBot)
    }

    @Test("At launch, a saved token becomes the bot; no token, no bot")
    func savedBot() throws {
        #expect(try PhoneSetup.savedBot(store: MemorySecretStore(testBotToken)) != nil)
        #expect(try PhoneSetup.savedBot(store: MemorySecretStore()) == nil)
        #expect(try PhoneSetup.savedBot(store: MemorySecretStore("corrupt")) == nil)
    }

    @Test("Error messages say what to do next")
    func messages() {
        for error in [PhoneSetup.Failure.badFormat, .rejected, .network, .keychain] {
            #expect(!error.message.isEmpty)
        }
        #expect(PhoneSetup.Failure.badFormat.message.contains("BotFather"))
    }
}
