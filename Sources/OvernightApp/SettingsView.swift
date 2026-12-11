import AppKit
import SwiftUI
import OvernightCore

/// The Settings window. Every change is saved and applied at once.
struct SettingsView: View {
    static let windowID = "settings"
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Form {
            Section("General") {
                Toggle(isOn: Binding(get: { model.launchAtLogin == .on || model.launchAtLogin == .needsApproval },
                                     set: { model.setLaunchAtLogin($0) })) {
                    row("Start Overnight when I log in",
                        "So agents are looked after again after a restart.")
                }
                .disabled(model.launchAtLogin == .unavailable)
                if let note = model.launchAtLoginError ?? model.launchAtLogin.note {
                    Text(note).font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Section("Power") {
                Stepper(value: $model.settings.batteryFloor, in: OvernightSettings.batteryFloorRange, step: 5) {
                    row("Sleep at or below \(model.settings.batteryFloor)% battery",
                        "Checked only while on battery. Overnight never goes below 5%.")
                }
                Toggle(isOn: $model.settings.allowLidClosedOnBattery) {
                    row("Stay awake with the lid closed on battery",
                        "Off: with the lid closed, agents keep the Mac awake only on the charger.")
                }
                Stepper(value: $model.settings.offlineGraceMinutes, in: OvernightSettings.offlineGraceRange) {
                    row("Let the Mac sleep after \(minutes(model.settings.offlineGraceMinutes)) offline",
                        "Agents can't do much without a network.")
                }
                Text("Overnight always lets the Mac sleep when it gets too hot.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Phone") {
                Stepper(value: $model.settings.phoneAfterIdleMinutes, in: OvernightSettings.phoneAfterIdleRange) {
                    row("Count me away after \(minutes(model.settings.phoneAfterIdleMinutes)) idle",
                        "Then approvals go to your phone. A closed lid or locked screen counts at once.")
                }
                Button("Phone and alerts…") {
                    openWindow(id: PhoneView.windowID)
                    NSApplication.shared.activate()
                }
            }

            Section("Watchdogs (while you're away)") {
                Stepper(value: $model.settings.stallMinutes, in: OvernightSettings.stallRange, step: 5) {
                    row("Warn when an agent makes no progress for \(minutes(model.settings.stallMinutes))", nil)
                }
                Stepper(value: $model.settings.loopRepeats, in: OvernightSettings.loopRange) {
                    row("Warn when the same command runs \(model.settings.loopRepeats) times in a row", nil)
                }
                Stepper(value: $model.settings.awayReportMinutes, in: OvernightSettings.awayReportRange, step: 10) {
                    row("Send \"While you were away\" after \(minutes(model.settings.awayReportMinutes)) away", nil)
                }
            }

            HStack {
                Spacer()
                Button("Restore defaults") { model.restoreDefaultSettings() }
                    .disabled(model.settings == OvernightSettings())
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshLaunchAtLogin() }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ title: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func minutes(_ value: Int) -> String {
        Alerts.duration(.seconds(value * 60))
    }
}
