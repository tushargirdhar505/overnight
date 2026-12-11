import AppKit
import SwiftUI
import OvernightCore
import OvernightSystem

/// The "Connect phone" window: paste a bot token → pair → settings.
struct PhoneView: View {
    static let windowID = "phone"

    @ObservedObject var model: AppModel
    @State private var token = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch model.phone {
            case .notConnected: connect
            case .pairing(let c): pairing(c)
            case .connected(let name): connected(name)
            }
            Divider()
            ntfy
        }
        .padding(22)
        .frame(width: 440)
    }

    private var connect: some View {
        Group {
            Text("Connect your phone").font(.title2.bold())
            Text("Overnight can send Claude's permission requests to Telegram when you're away from your Mac, with Allow and Deny buttons, and tell you when Claude finishes.")
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text("1. In Telegram, open **@BotFather** and send **/newbot**.")
                Link("Open @BotFather", destination: URL(string: "https://t.me/BotFather")!)
                Text("2. Pick a name. BotFather replies with a **token**.")
                Text("3. Copy the token and paste it here:")
            }
            SecureField("Bot token", text: $token)
                .textFieldStyle(.roundedBorder)
                .onSubmit(submit)
            if let error = model.phoneError {
                Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                if model.phoneBusy { ProgressView().controlSize(.small) }
                Button("Connect", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(token.isEmpty || model.phoneBusy)
            }
            Text("The token stays in your Mac's Keychain. Telegram bot chats aren't end-to-end encrypted, so Overnight hides passwords and keys in commands before sending them.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func submit() {
        guard !token.isEmpty, !model.phoneBusy else { return }
        model.connectPhone(token: token)
        token = ""
    }

    private func pairing(_ c: PhoneSetup.Connected) -> some View {
        Group {
            Text("Almost done").font(.title2.bold())
            Text("Open your bot on your phone and press **Start**. The link sends your one-time code.")
                .fixedSize(horizontal: false, vertical: true)
            Link("Open @\(c.username) in Telegram", destination: c.link)
            Text("Or send this code to @\(c.username):")
            Text(c.code).font(.system(.title, design: .monospaced).bold()).textSelection(.enabled)
            HStack {
                ProgressView().controlSize(.small)
                Text("Waiting for your phone… (the code works for 10 minutes)").foregroundStyle(.secondary)
            }
            HStack {
                Button("Cancel", role: .cancel) { model.disconnectPhone() }
                Spacer()
                Button("New code") { model.newPairingCode() }
            }
        }
    }

    private var ntfy: some View {
        Group {
            Toggle("Also send alerts with ntfy", isOn: $model.ntfyEnabled)
            if model.ntfyEnabled {
                Text("In the ntfy app, subscribe to this topic:")
                Text(model.ntfyTopic).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                if let url = model.ntfySubscribeURL { Link("Open the topic in a browser", destination: url) }
                TextField("Server (empty = ntfy.sh)", text: $model.ntfyServer)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.applyNtfy() }
                if let status = model.ntfyStatus {
                    Text(status).font(.caption).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Send test") { model.applyNtfy(); model.sendNtfyTest() }
                    Spacer()
                    Button("New topic") { model.newNtfyTopic() }
                }
            }
            Text("ntfy gets alerts only (stuck agents, network drops, the away report, finished). Approvals stay on Telegram. Anyone who knows the topic can read the alerts, so keep it private.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func connected(_ name: String) -> some View {
        Group {
            Text("✅ Connected to @\(name)").font(.title2.bold())
            Toggle("Ask on my phone when I'm away from the Mac", isOn: $model.phoneApprovals)
            Text("Away means the lid is closed, the screen is locked, or no keyboard or mouse use for 2 minutes. At the Mac, Claude asks you on screen as usual. If you don't answer on the phone within 9 minutes, the question waits for you on the Mac.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Send test message") { model.sendTestMessage() }
                Spacer()
                Button("Disconnect phone", role: .destructive) { model.disconnectPhone() }
            }
        }
    }
}
