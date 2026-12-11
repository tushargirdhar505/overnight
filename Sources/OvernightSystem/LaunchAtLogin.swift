import Foundation
import ServiceManagement

/// Something macOS can start at login (the real one is the app itself).
public protocol LoginItemControlling: Sendable {
    var status: HelperInstallStatus { get }
    func register() throws
    func unregister() throws
    func openSettings()
}

/// Overnight itself, as a login item (System Settings → General → Login Items).
public struct MainAppLoginItem: LoginItemControlling {
    public init() {}
    public var status: HelperInstallStatus { HelperInstallStatus(SMAppService.mainApp.status) }
    public func register() throws { try SMAppService.mainApp.register() }
    public func unregister() throws { try SMAppService.mainApp.unregister() }
    public func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}

/// The "Start Overnight when I log in" switch. macOS keeps the truth; this only asks and reports.
public struct LaunchAtLogin: Sendable {
    public enum State: Equatable, Sendable {
        case on, off, needsApproval, unavailable

        public var note: String? {
            switch self {
            case .on, .off: nil
            case .needsApproval: "Allow Overnight in System Settings → General → Login Items."
            case .unavailable: "macOS can't find this copy of Overnight. Move it to Applications and try again."
            }
        }
    }

    public enum Failure: Error, Equatable {
        case couldNotChange
        public var message: String { "macOS didn't accept the change. Try again, or use System Settings → General → Login Items." }
    }

    private let item: LoginItemControlling

    public init(item: LoginItemControlling = MainAppLoginItem()) {
        self.item = item
    }

    public var state: State {
        switch item.status {
        case .enabled: .on
        case .notRegistered: .off
        case .requiresApproval: .needsApproval
        case .notFound: .unavailable
        }
    }

    /// Whether the switch shows on (registered, even if macOS still wants approval).
    public var isOn: Bool { state == .on || state == .needsApproval }

    public func set(_ on: Bool) -> Result<State, Failure> {
        if on, state == .needsApproval {
            item.openSettings()
            return .success(state)
        }
        guard on != isOn else { return .success(state) }
        do {
            if on { try item.register() } else { try item.unregister() }
        } catch {
            return .failure(.couldNotChange)
        }
        if state == .needsApproval { item.openSettings() }
        return .success(state)
    }
}
