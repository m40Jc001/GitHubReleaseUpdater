import Foundation
import Security

enum CodeSignature {
    /// Validates the whole bundle signature (ad-hoc signatures are valid) and, when `requirement` is given,
    /// that the signature satisfies it. The requirement is checked cryptographically against the
    /// certificate chain, so a forged Team ID field in an ad-hoc signature does not pass.
    static func check(_ app: URL, requirement: String?) throws {
        let code = try staticCode(app)
        var compiled: SecRequirement?
        if let requirement {
            let status = SecRequirementCreateWithString(requirement as CFString, [], &compiled)
            guard status == errSecSuccess, compiled != nil else {
                throw UpdaterError.invalidConfiguration("code requirement \"\(requirement)\" does not compile (OSStatus \(status))")
            }
        }
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        var error: Unmanaged<CFError>?
        let status = SecStaticCodeCheckValidityWithErrors(code, flags, compiled, &error)
        guard status == errSecSuccess else {
            let message = (error?.takeRetainedValue()).map { CFErrorCopyDescription($0) as String } ?? "OSStatus \(status)"
            if let requirement, status == errSecCSReqFailed {
                throw UpdaterError.signatureRequirementNotMet(requirement: requirement, message: message)
            }
            throw UpdaterError.invalidSignature("\(app.lastPathComponent): \(message)")
        }
    }

    /// The installed app's designated requirement when it is signed by a team, otherwise nil.
    /// Ad-hoc designated requirements pin one exact build (cdhash), so they cannot describe an update.
    static func updateRequirement(forInstalledApp app: URL) throws -> String? {
        guard try teamIdentifier(of: app) != nil else { return nil }
        let code = try staticCode(app)
        var requirement: SecRequirement?
        var status = SecCodeCopyDesignatedRequirement(code, [], &requirement)
        guard status == errSecSuccess, let requirement else {
            throw UpdaterError.invalidSignature("cannot read the designated requirement of \(app.lastPathComponent) (OSStatus \(status))")
        }
        var text: CFString?
        status = SecRequirementCopyString(requirement, [], &text)
        guard status == errSecSuccess, let text else {
            throw UpdaterError.invalidSignature("cannot read the designated requirement of \(app.lastPathComponent) (OSStatus \(status))")
        }
        return text as String
    }

    /// Unauthenticated: only use it after `check` passed, or on the app that is already installed.
    static func teamIdentifier(of bundle: URL) throws -> String? {
        var info: CFDictionary?
        let status = SecCodeCopySigningInformation(try staticCode(bundle), SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        guard status == errSecSuccess, let dict = info as? [String: Any] else {
            throw UpdaterError.invalidSignature("cannot read the signing information of \(bundle.lastPathComponent) (OSStatus \(status))")
        }
        return dict[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// Requirement used by `updater-doctor --team-id`: a Developer ID or Apple Development certificate of that team.
    static func teamRequirement(_ team: String) -> String {
        "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }

    private static func staticCode(_ url: URL) throws -> SecStaticCode {
        var code: SecStaticCode?
        let status = SecStaticCodeCreateWithPath(url as CFURL, [], &code)
        guard status == errSecSuccess, let code else {
            throw UpdaterError.invalidSignature("cannot read the code signature of \(url.lastPathComponent) (OSStatus \(status))")
        }
        return code
    }
}
