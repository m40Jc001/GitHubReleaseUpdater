import Foundation

public enum UpdaterError: LocalizedError, Equatable {
    case invalidConfiguration(String)
    case http(status: Int, url: String)
    case rateLimited(resetsAt: Date?)
    case noEligibleRelease(repository: String, assetName: String, tagPrefix: String)
    case missingDigest(tag: String, asset: String)
    case untrustedURL(String)
    case checksumMismatch(expected: String, actual: String)
    case unsafeArchive(String)
    case invalidPackage(String)
    case versionMismatch(tag: String, bundleVersion: String)
    case bundleIdentifierMismatch(expected: String, actual: String?)
    case invalidSignature(String)
    case signatureRequirementNotMet(requirement: String, message: String)
    case incompatible(String)
    case notNewer(installed: String, offered: String)
    case unreadableInstalledVersion(String)
    case appTranslocated(String)
    case notWritable(String)
    case downloadIncomplete
    case downloadTooLarge(limit: Int64)
    case toolFailed(tool: String, status: Int32, message: String)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration(let why):
            return "Invalid updater configuration: \(why)"
        case .http(let status, let url):
            return "GitHub returned HTTP \(status) for \(url)."
        case .rateLimited(let reset):
            let when = reset.map { " Try again after \(ISO8601DateFormatter().string(from: $0))." } ?? ""
            return "GitHub API rate limit reached." + when
        case .noEligibleRelease(let repo, let asset, let prefix):
            return "No published release in \(repo) has a tag like \"\(prefix)1.2.3\" and an asset named \(asset)."
        case .missingDigest(let tag, let asset):
            return "Release \(tag) has no sha256 digest for \(asset), so it cannot be verified."
        case .untrustedURL(let url):
            return "Refusing to download from a non-GitHub URL: \(url)"
        case .checksumMismatch(let expected, let actual):
            return "Downloaded file has sha256 \(actual), but the release says \(expected)."
        case .unsafeArchive(let why):
            return "Unsafe archive: \(why)"
        case .invalidPackage(let why):
            return "Invalid update package: \(why)"
        case .versionMismatch(let tag, let bundleVersion):
            return "The app inside the archive is version \(bundleVersion), but the release tag is \(tag)."
        case .bundleIdentifierMismatch(let expected, let actual):
            return "The app inside the archive has bundle identifier \(actual ?? "(none)"), expected \(expected)."
        case .invalidSignature(let why):
            return "Invalid code signature: \(why)"
        case .signatureRequirementNotMet(let requirement, let message):
            return "The update is not signed the way the installed app is (requirement: \(requirement)): \(message)"
        case .incompatible(let why):
            return "The update cannot run on this Mac: \(why)"
        case .notNewer(let installed, let offered):
            return "Version \(offered) is not newer than the installed \(installed)."
        case .unreadableInstalledVersion(let path):
            return "Cannot read CFBundleShortVersionString from \(path)."
        case .appTranslocated(let path):
            return "The app is running from a translocated location (\(path)). Move it to the Applications folder and open it again."
        case .notWritable(let path):
            return "No permission to replace files in \(path)."
        case .downloadIncomplete:
            return "The download did not finish."
        case .downloadTooLarge(let limit):
            return "The download is larger than the \(limit) bytes the release lists for this asset."
        case .toolFailed(let tool, let status, let message):
            return "\(tool) failed with status \(status): \(message)"
        }
    }
}
