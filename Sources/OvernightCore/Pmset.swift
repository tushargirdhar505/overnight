/// `pmset`, the macOS power-management tool. Running it (as root) is the helper's job (part 2);
/// building its arguments and reading its output is pure and lives here.
public enum Pmset {
    public static let path = "/usr/bin/pmset"

    /// `pmset -a disablesleep 1` keeps the Mac awake even with the lid closed (spike: PASS).
    public static func arguments(sleepDisabled: Bool) -> [String] {
        ["-a", "disablesleep", sleepDisabled ? "1" : "0"]
    }

    /// Reads ` SleepDisabled\t\t1` from `pmset -g`. nil = not found or unreadable.
    public static func sleepDisabled(fromSettingsOutput output: String) -> Bool? {
        for line in output.split(separator: "\n") {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count == 2, fields[0] == "SleepDisabled" else { continue }
            switch fields[1] {
            case "1": return true
            case "0": return false
            default: return nil
            }
        }
        return nil
    }
}
