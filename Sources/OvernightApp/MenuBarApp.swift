import AppKit
import SwiftUI
import OvernightCore
import OvernightSystem

struct OvernightMenuBarApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: model.snapshot.map(MenuText.icon)?.symbolName ?? MenuIcon.asleep.symbolName)
        }
        .menuBarExtraStyle(.menu)

        Window("Overnight · Phone", id: PhoneView.windowID) {
            PhoneView(model: model)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)

        Window("Overnight · Settings", id: SettingsView.windowID) {
            SettingsView(model: model)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
    }
}

/// Lays out MenuText (all wording lives there, unit-tested).
struct MenuContent: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if let s = model.snapshot {
            Text(MenuText.headline(s))
            Divider()
            if s.sessions.isEmpty {
                Text("No agents running")
            } else {
                ForEach(s.sessions, id: \.id) { Text(MenuText.sessionLine($0)) }
            }
            Divider()
            Text(MenuText.powerLine(s.readings))
            Text(MenuText.helperLine(s.helper))
            Text(model.phoneLine)
        } else {
            Text("Starting…")
        }

        if let report = model.snapshot?.awayReport {
            Divider()
            let alert = Alerts.awayReport(report)
            Menu(alert.title) {
                ForEach(Array(alert.body.split(separator: "\n").enumerated()), id: \.offset) { Text(String($0.element)) }
                Divider()
                Button("Dismiss") { model.dismissAwayReport() }
            }
        }

        if let notice = model.notice {
            Divider()
            Text("ℹ️ " + notice)
            Button("OK") { model.dismissNotice() }
        }

        if let problem = model.problem {
            Divider()
            Text("⚠️ " + problem)
        }

        Divider()
        Toggle("Pause (sleep normally)", isOn: $model.paused)
        Toggle("Stay awake with lid closed on battery", isOn: $model.settings.allowLidClosedOnBattery)

        Divider()
        if model.hooks == .installed {
            Button("Remove Claude Code hooks") { model.removeHooks() }
        } else {
            Button(model.hooks == .needsUpdate ? "Update Claude Code hooks" : "Connect to Claude Code") {
                model.installHooks()
            }
        }
        if model.codexAvailable {
            if model.codexHooks == .installed {
                Button("Remove Codex hooks") { model.removeCodexHooks() }
            } else {
                Button(model.codexHooks == .needsUpdate ? "Update Codex hooks" : "Connect to Codex") {
                    model.installCodexHooks()
                }
            }
        }
        Button(model.phoneMenuTitle) {
            openWindow(id: PhoneView.windowID)
            NSApplication.shared.activate()
        }
        Button("Settings…") {
            openWindow(id: SettingsView.windowID)
            NSApplication.shared.activate()
        }
        .keyboardShortcut(",")
        if model.helperInstall != .enabled {
            Button(model.helperInstall == .requiresApproval ? "Approve helper in System Settings…" : "Install helper…") {
                model.installHelper()
            }
        }

        Divider()
        Button("Quit Overnight") { model.quit() }
            .keyboardShortcut("q")
    }
}
