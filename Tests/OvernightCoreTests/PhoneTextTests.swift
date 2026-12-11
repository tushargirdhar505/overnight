import Foundation
import Testing
@testable import OvernightCore

@Suite("Secret hiding")
struct RedactorTests {
    @Test("Known secret shapes are hidden", arguments: [
        "sk-ant-api03-AbCdEfGhIjKlMnOpQrStUvWx",
        "sk-proj-AbCdEfGhIjKlMnOpQrStUvWx1234",
        "ghp_AbCdEfGhIjKlMnOpQrStUvWxYz0123456789",
        "github_pat_11ABCDEFG0123456789_abcdefghijklmnop",
        "xoxb-123456789012-abcdefghijkl",
        "AKIAIOSFODNN7EXAMPLE",
        "123456789:AAH-abcdefghijklmnopqrstuvwxyz012345",
        "glpat-AbCdEfGhIjKlMnOpQrSt",
        "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U",
    ])
    func knownShapes(secret: String) {
        let out = Redactor.redact("curl -H x \(secret) end")
        #expect(!out.contains(secret))
        #expect(out.hasPrefix("curl -H x "))
        #expect(out.hasSuffix(" end"))
        #expect(out.contains(Redactor.mask))
    }

    @Test("Values after secret-sounding names are hidden, the names stay", arguments: [
        ("export API_KEY=abc123def", "export API_KEY=•••"),
        ("PASSWORD='hunter2' npm start", "PASSWORD=••• npm start"),
        (#"{"token": "abc.def"}"#, #"{"token": •••}"#),
        ("mysql -u root --password=s3cret db", "mysql -u root --password=••• db"),
        ("client_secret: zzz", "client_secret: •••"),
        ("Authorization: Bearer abc.def-ghi", "Authorization: Bearer •••"),
    ])
    func namedValues(input: String, expected: String) {
        #expect(Redactor.redact(input) == expected)
    }

    @Test("Passwords inside URLs are hidden")
    func urlPasswords() {
        #expect(Redactor.redact("git clone https://me:p4ss@github.com/x.git")
                == "git clone https://me:•••@github.com/x.git")
        #expect(Redactor.redact("psql postgres://admin:hunter2@db:5432/app")
                == "psql postgres://admin:•••@db:5432/app")
    }

    @Test("Private keys are hidden whole")
    func privateKeys() {
        let key = "-----BEGIN OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXk\nAAAA\n-----END OPENSSH PRIVATE KEY-----"
        #expect(Redactor.redact("echo '\(key)' > k") == "echo '•••' > k")
    }

    @Test("Ordinary commands are left alone", arguments: [
        "npm install", "git push origin main", "rm -rf node_modules", "swift test --filter Token",
        "ls ~/Library/Keychains", "cat password-reset.md", "https://example.com/path?q=1",
    ])
    func ordinary(input: String) {
        #expect(Redactor.redact(input) == input)
    }
}

@Suite("Phone messages")
struct PhoneTextTests {
    private let t0 = ContinuousClock.now

    private func request(tool: String = "Bash", detail: String = "npm install",
                         folder: String? = "my-app") -> ApprovalRequest {
        ApprovalRequest(id: "1", token: "tok", sessionID: "s1", folder: folder, toolName: tool,
                        detail: detail, openedAt: t0, expiresAt: t0.advanced(by: .seconds(540)))
    }

    @Test("An approval shows the folder, the tool and what it will do")
    func approval() {
        let text = PhoneText.approval(request())
        #expect(text == """
        🔐 my-app wants to use Bash

        npm install

        Answer within 9 min, or it waits for you on the Mac.
        """)
    }

    @Test("Approvals hide secrets and shorten long details")
    func approvalSafe() {
        let long = "echo " + String(repeating: "a", count: 2000) + " API_KEY=zzz"
        let text = PhoneText.approval(request(detail: "TOKEN=abc " + long))
        #expect(!text.contains("abc"))
        #expect(text.count < 1200)
        #expect(text.contains("…"))
    }

    @Test("A missing folder or detail still reads well")
    func approvalSparse() {
        let text = PhoneText.approval(request(tool: "WebSearch", detail: "", folder: nil))
        #expect(text.hasPrefix("🔐 Claude wants to use WebSearch\n\n"))
        #expect(!text.contains("\n\n\n"))
    }

    @Test("The two buttons carry the request's token")
    func buttons() {
        #expect(PhoneText.approvalButtons(token: "tok") == [[
            TelegramButton(text: "✅ Allow", data: "a:tok"),
            TelegramButton(text: "❌ Deny", data: "d:tok"),
        ]])
    }

    @Test("After a decision the message says what happened and loses its buttons", arguments: [
        (ApprovalAnswer.allow, "✅ Allowed"), (.deny, "❌ Denied"),
    ])
    func decided(answer: ApprovalAnswer, mark: String) {
        let text = PhoneText.decided(request(), answer)
        #expect(text.hasPrefix(mark + " · my-app · Bash\n\nnpm install"))
    }

    @Test("Expired requests say they went to the Mac")
    func expired() {
        #expect(PhoneText.expired(request()).hasPrefix("⌛ Sent to the Mac · my-app · Bash"))
    }

    @Test("Finished shows the start of Claude's last message, with secrets hidden")
    func finished() {
        let text = PhoneText.finished(folder: "my-app", lastMessage: "Done. I set API_KEY=zzz and ran tests.")
        #expect(text == "✅ my-app finished\n\nDone. I set API_KEY=••• and ran tests.")
        #expect(PhoneText.finished(folder: nil, lastMessage: nil) == "✅ Claude finished")
        let long = PhoneText.finished(folder: "x", lastMessage: String(repeating: "b", count: 3000))
        #expect(long.count < 700)
    }

    @Test("Toast texts for taps are short")
    func toasts() {
        #expect(PhoneText.tapResult(.decided(request(), .allow)) == "Allowed")
        #expect(PhoneText.tapResult(.decided(request(), .deny)) == "Denied")
        #expect(PhoneText.tapResult(.alreadyDecided(.allow)) == "Already allowed")
        #expect(PhoneText.tapResult(.expired) == "Too late: it went to the Mac")
        #expect(PhoneText.tapResult(.unknown) == "This request is no longer open")
    }

    @Test("Help lists the commands")
    func help() {
        let text = PhoneText.help
        for command in ["/status", "/pause", "/resume"] { #expect(text.contains(command)) }
    }
}
