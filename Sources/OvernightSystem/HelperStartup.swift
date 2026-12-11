/// Checks the root helper makes before it touches anything.
public enum HelperStartup {
    /// How often the helper checks its lease, battery and heat.
    public static let tickInterval: Duration = .seconds(5)

    public enum Failure: Error, Equatable, Sendable {
        case notRoot, notSigned

        public var message: String {
            switch self {
            case .notRoot:
                "overnight-helper must run as root. It is started by launchd once the Overnight app installs it."
            case .notSigned:
                "overnight-helper must be code-signed with a team ID, so it can check that callers are the signed Overnight app."
            }
        }
    }

    /// The code-signing rule callers must satisfy, or why the helper must not start.
    public static func clientRequirement(uid: UInt32, identity: CodeSigningIdentity?) -> Result<String, Failure> {
        guard uid == 0 else { return .failure(.notRoot) }
        guard let teamID = identity?.teamID,
              let requirement = try? CodeRequirement.make(identifier: HelperIdentity.appIdentifier, teamID: teamID)
        else { return .failure(.notSigned) }
        return .success(requirement)
    }
}
