import Foundation

/// A release that passed every check and can be downloaded.
public struct AvailableUpdate: Sendable, Equatable {
    public let tag: String
    public let version: SemanticVersion
    public let downloadURL: URL
    public let size: Int
    /// Lowercase hex sha256 of the zip, taken from the asset's GitHub `digest`.
    public let sha256: String
    public let releaseNotes: String?
    public let releasePage: URL?
}

package enum TrustPolicy {
    /// Only `https` on `github.com` or a `*.githubusercontent.com` host, which is where release assets
    /// are stored and redirected to.
    package static func isTrustedDownloadURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".githubusercontent.com")
    }

    /// `"sha256:<64 hex>"` → lowercase hex, anything else → nil.
    package static func sha256Hex(fromDigest digest: String?) -> String? {
        guard let digest, digest.hasPrefix("sha256:") else { return nil }
        let hex = digest.dropFirst("sha256:".count).lowercased()
        guard hex.count == 64, hex.allSatisfy({ $0.isASCIIDigit || ("a"..."f").contains($0) }) else { return nil }
        return String(hex)
    }
}

package enum ReleaseSelector {
    package enum Verdict: Equatable, Sendable {
        case eligible(SemanticVersion, GitHubAsset)
        case draft
        case prerelease
        case tagIsNotAVersion
        case missingAsset(expected: String)
    }

    /// Why each release is or is not a candidate. `updater-doctor` prints this list.
    package static func evaluate(_ releases: [GitHubRelease], configuration: UpdaterConfiguration) -> [(release: GitHubRelease, verdict: Verdict)] {
        releases.map { release in
            if release.draft { return (release, .draft) }
            if release.prerelease && !configuration.includePrereleases { return (release, .prerelease) }
            guard let version = configuration.version(fromTag: release.tagName) else { return (release, .tagIsNotAVersion) }
            if version.isPrerelease && !configuration.includePrereleases { return (release, .prerelease) }
            let expected = configuration.assetName(forTag: release.tagName)
            guard let asset = release.assets.first(where: { $0.name == expected }) else { return (release, .missingAsset(expected: expected)) }
            return (release, .eligible(version, asset))
        }
    }

    /// The highest eligible release. Its asset must carry a sha256 digest and a GitHub download URL;
    /// if the newest release fails those checks the error is thrown instead of silently offering an older one.
    package static func latest(from releases: [GitHubRelease], configuration: UpdaterConfiguration) throws -> AvailableUpdate {
        try makeUpdate(try newestEligible(from: releases, configuration: configuration))
    }

    static func newestEligible(from releases: [GitHubRelease], configuration: UpdaterConfiguration) throws -> (GitHubRelease, SemanticVersion, GitHubAsset) {
        let candidates = evaluate(releases, configuration: configuration).compactMap { item -> (GitHubRelease, SemanticVersion, GitHubAsset)? in
            guard case let .eligible(version, asset) = item.verdict else { return nil }
            return (item.release, version, asset)
        }
        guard let newest = candidates.max(by: { $0.1 < $1.1 }) else {
            throw UpdaterError.noEligibleRelease(repository: configuration.repository,
                                                 assetName: configuration.assetName,
                                                 tagPrefix: configuration.tagPrefix)
        }
        return newest
    }

    static func makeUpdate(_ candidate: (GitHubRelease, SemanticVersion, GitHubAsset)) throws -> AvailableUpdate {
        let (release, version, asset) = candidate
        guard let sha = TrustPolicy.sha256Hex(fromDigest: asset.digest) else {
            throw UpdaterError.missingDigest(tag: release.tagName, asset: asset.name)
        }
        guard TrustPolicy.isTrustedDownloadURL(asset.browserDownloadUrl) else {
            throw UpdaterError.untrustedURL(asset.browserDownloadUrl.absoluteString)
        }
        return AvailableUpdate(tag: release.tagName, version: version, downloadURL: asset.browserDownloadUrl,
                               size: asset.size, sha256: sha, releaseNotes: release.body, releasePage: release.htmlUrl)
    }
}
