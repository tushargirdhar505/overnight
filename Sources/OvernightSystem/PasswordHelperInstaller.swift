import AppKit
import Foundation
import OvernightCore

/// The free download's helper installer: asks for the user's password once and installs
/// the helper as a classic launchd daemon (see `ClassicHelperInstall`).
public struct PasswordHelperInstaller: HelperInstalling, @unchecked Sendable {
    public enum Failure: Error, Equatable {
        case cancelled
        case failed(Int)

        public init(appleScriptError code: Int) {
            self = code == -128 ? .cancelled : .failed(code)
        }

        public var message: String {
            switch self {
            case .cancelled: "Cancelled. Overnight needs your password once to install its helper."
            case .failed(let code): "macOS couldn't install the helper (error \(code))."
            }
        }
    }

    private let label = HelperIdentity.helperIdentifier
    private let bundledHelper: String
    private let read: (String) -> Data?
    private let writeTemp: (Data) throws -> String
    private let runAsAdmin: (String) throws -> Void

    public init(bundledHelper: String,
                read: @escaping (String) -> Data? = { FileManager.default.contents(atPath: $0) },
                writeTemp: @escaping (Data) throws -> String = PasswordHelperInstaller.writeTempFile,
                runAsAdmin: @escaping (String) throws -> Void = PasswordHelperInstaller.runAppleScript) {
        self.bundledHelper = bundledHelper
        self.read = read
        self.writeTemp = writeTemp
        self.runAsAdmin = runAsAdmin
    }

    public var status: HelperInstallStatus {
        switch ClassicHelperInstall.status(plistInstalled: read(ClassicHelperInstall.plistPath(label: label)) != nil,
                                           installedHelper: read(ClassicHelperInstall.helperPath(label: label)),
                                           bundledHelper: read(bundledHelper)) {
        case .enabled: .enabled
        case .outdated, .notInstalled: .notRegistered
        }
    }

    public func register() throws {
        let job = ClassicHelperInstall.plist(label: label, program: ClassicHelperInstall.helperPath(label: label),
                                             appIdentifier: HelperIdentity.appIdentifier)
        let source = try writeTemp(job)
        try runAsAdmin(ClassicHelperInstall.appleScript(shell: ClassicHelperInstall.installScript(
            label: label, bundledHelper: bundledHelper, plistSource: source)))
    }

    public func unregister() throws {
        try runAsAdmin(ClassicHelperInstall.appleScript(shell: ClassicHelperInstall.uninstallScript(label: label)))
    }

    /// Nothing to approve: the password prompt was the approval.
    public func openApprovalSettings() {}

    public static func writeTempFile(_ data: Data) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("overnight-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = dir.appendingPathComponent("job.plist")
        try data.write(to: file)
        return file.path
    }

    public static func runAppleScript(_ source: String) throws {
        var error: NSDictionary?
        let run = {
            guard let script = NSAppleScript(source: source) else { error = [NSAppleScript.errorNumber: 1]; return }
            script.executeAndReturnError(&error)
        }
        if Thread.isMainThread { run() } else { DispatchQueue.main.sync(execute: run) }
        if let error {
            throw Failure(appleScriptError: (error[NSAppleScript.errorNumber] as? Int) ?? 1)
        }
    }
}

/// Picks how to install the helper: macOS's own registration for team-signed builds,
/// the password install for the free (ad-hoc signed) download.
public enum HelperInstallers {
    public static func make(teamID: String?, bundlePath: String) -> HelperInstalling {
        if teamID != nil { return SMAppServiceInstaller() }
        return PasswordHelperInstaller(bundledHelper: bundlePath + "/Contents/MacOS/overnight-helper")
    }
}
