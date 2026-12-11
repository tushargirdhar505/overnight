import Foundation

/// Installing the root helper the classic way, with the user's password: copy it to
/// /Library/PrivilegedHelperTools and load a launchd job from /Library/LaunchDaemons.
/// Used by the free (ad-hoc signed) download, which macOS won't let register a helper
/// through SMAppService. Pure: builds the files and scripts; the system side runs them.
public enum ClassicHelperInstall {
    public enum Status: Equatable, Sendable {
        case enabled
        /// Installed, but an older helper than the one in this app.
        case outdated
        case notInstalled
    }

    public static func helperPath(label: String) -> String { "/Library/PrivilegedHelperTools/\(label)" }
    public static func plistPath(label: String) -> String { "/Library/LaunchDaemons/\(label).plist" }

    public static func plist(label: String, program: String, appIdentifier: String) -> Data {
        let job: [String: Any] = [
            "Label": label,
            "Program": program,
            "MachServices": [label: true],
            "AssociatedBundleIdentifiers": [appIdentifier],
            "RunAtLoad": true,
            "KeepAlive": true,
        ]
        return (try? PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)) ?? Data()
    }

    /// Single-quotes for /bin/sh: nothing inside is interpreted.
    public static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    public static func installScript(label: String, bundledHelper: String, plistSource: String) -> String {
        let helper = helperPath(label: label), plist = plistPath(label: label)
        return """
            set -e
            /bin/mkdir -p /Library/PrivilegedHelperTools
            /bin/launchctl bootout system/\(label) 2>/dev/null || true
            /usr/bin/install -m 0755 -o root -g wheel \(quote(bundledHelper)) \(quote(helper))
            /usr/bin/xattr -c \(quote(helper))
            /usr/bin/install -m 0644 -o root -g wheel \(quote(plistSource)) \(quote(plist))
            for i in 1 2 3 4 5; do /bin/launchctl bootstrap system \(quote(plist)) && exit 0; sleep 1; done
            exit 1
            """
    }

    public static func uninstallScript(label: String) -> String {
        """
        /bin/launchctl bootout system/\(label) 2>/dev/null || true
        /bin/rm -f \(quote(plistPath(label: label))) \(quote(helperPath(label: label)))
        """
    }

    /// Runs `shell` as root after macOS asks for the user's password.
    public static func appleScript(shell: String) -> String {
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(escaped)\" with administrator privileges"
    }

    /// `bundledHelper` nil (can't read it) trusts what's installed.
    public static func status(plistInstalled: Bool, installedHelper: Data?, bundledHelper: Data?) -> Status {
        guard plistInstalled, let installedHelper else { return .notInstalled }
        if let bundledHelper, bundledHelper != installedHelper { return .outdated }
        return .enabled
    }
}

/// Where the app runs from. macOS runs a downloaded app that wasn't moved out of Downloads
/// from a hidden temporary copy ("App Translocation"); hooks and the helper would point there.
public enum AppLocation {
    public static func problem(bundlePath: String) -> String? {
        guard bundlePath.contains("/AppTranslocation/") else { return nil }
        return "Move Overnight to your Applications folder, then open it again."
    }
}
