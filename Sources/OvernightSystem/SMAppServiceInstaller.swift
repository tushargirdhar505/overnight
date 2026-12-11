import ServiceManagement

extension HelperInstallStatus {
    init(_ status: SMAppService.Status) {
        switch status {
        case .enabled: self = .enabled
        case .requiresApproval: self = .requiresApproval
        case .notRegistered: self = .notRegistered
        case .notFound: self = .notFound
        @unknown default: self = .notFound
        }
    }
}

/// The real installer: registers `Contents/Library/LaunchDaemons/tech.tushargirdhar.overnight.helper.plist`
/// from the running app bundle with launchd. The user approves it once in System Settings.
public struct SMAppServiceInstaller: HelperInstalling {
    public init() {}

    private var service: SMAppService { .daemon(plistName: HelperIdentity.launchdPlistName) }

    public var status: HelperInstallStatus { HelperInstallStatus(service.status) }
    public func register() throws { try service.register() }
    public func unregister() throws { try service.unregister() }
    public func openApprovalSettings() { SMAppService.openSystemSettingsLoginItems() }
}
