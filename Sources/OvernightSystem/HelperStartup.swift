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
        guard let identity else { return .failure(.notSigned) }
        if let teamID = identity.teamID {
            // Team-signed: only our app, signed by the same team.
            guard let requirement = try? CodeRequirement.make(identifier: HelperIdentity.appIdentifier, teamID: teamID)
            else { return .failure(.notSigned) }
            return .success(requirement)
        }
        // Ad-hoc signed (the free public download): there's no team to check, so the app is
        // recognised by its app ID. The helper can only keep the Mac awake or let it sleep,
        // and still refuses on low battery or heat, so a lookalike can't do much.
        guard identity.identifier == HelperIdentity.helperIdentifier,
              let requirement = try? CodeRequirement.make(identifier: HelperIdentity.appIdentifier, teamID: nil)
        else { return .failure(.notSigned) }
        return .success(requirement)
    }
}
