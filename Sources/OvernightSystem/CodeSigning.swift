import Foundation
import Security

/// Builds code-signing requirement strings (the "who may talk to me" rule for XPC).
public enum CodeRequirement {
    public struct InvalidValue: Error, Equatable {}

    /// With a team ID: only code with this identifier, signed by an Apple-issued certificate
    /// belonging to this team. Without one (tests, unsigned dev builds): identifier only.
    /// Values are checked strictly, so they can't smuggle extra requirement syntax in.
    public static func make(identifier: String, teamID: String?) throws -> String {
        guard !identifier.isEmpty,
              identifier.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") })
        else { throw InvalidValue() }
        guard let teamID else { return #"identifier "\#(identifier)""# }
        guard teamID.count == 10, teamID.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) })
        else { throw InvalidValue() }
        return #"identifier "\#(identifier)" and anchor apple generic and certificate leaf[subject.OU] = "\#(teamID)""#
    }
}

/// Who signed the running program.
public struct CodeSigningIdentity: Equatable, Sendable {
    public let identifier: String
    /// nil for ad-hoc / unsigned builds.
    public let teamID: String?

    public static func current() -> CodeSigningIdentity? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any],
              let identifier = dict[kSecCodeInfoIdentifier as String] as? String
        else { return nil }
        return CodeSigningIdentity(identifier: identifier, teamID: dict[kSecCodeInfoTeamIdentifier as String] as? String)
    }
}
