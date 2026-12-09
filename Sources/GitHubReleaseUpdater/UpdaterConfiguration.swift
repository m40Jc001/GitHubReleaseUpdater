import Foundation

/// Where to look for updates and how releases are named.
///
/// The only required value is `repository`. With the defaults, a release qualifies when its tag is
/// `v` + a version (`v1.4.2`) and it has an asset named `<YourApp>.zip` that contains `YourApp.app`.
public struct UpdaterConfiguration: Sendable {
    /// `"owner/name"` of the public GitHub repository that publishes the releases.
    public var repository: String
    /// File name of the zip asset to download, for example `MyApp.zip`.
    /// Defaults to the app's `CFBundleExecutable` + `.zip`.
    ///
    /// For file names that change with every release, use `{version}` (the tag without `tagPrefix`)
    /// or `{tag}` (the whole tag): `"MyApp-{version}.zip"` matches `MyApp-1.2.0.zip` in release `v1.2.0`.
    public var assetName: String
    /// Text before the version number in the tag. `"v"` matches `v1.2.3`; use `""` for bare `1.2.3` tags,
    /// or something like `"myapp-v"` when one repository publishes several products.
    public var tagPrefix: String
    /// Also offer releases marked as pre-release on GitHub.
    public var includePrereleases: Bool
    /// How many pages of 100 releases to read at most.
    public var maxPages: Int

    public init(repository: String,
                assetName: String? = nil,
                tagPrefix: String = "v",
                includePrereleases: Bool = false,
                maxPages: Int = 10) {
        self.repository = repository
        self.assetName = assetName ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleExecutable") as? String).map { $0 + ".zip" } ?? ""
        self.tagPrefix = tagPrefix
        self.includePrereleases = includePrereleases
        self.maxPages = maxPages
    }

    func validated() throws -> UpdaterConfiguration {
        let parts = repository.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".."
                  && $0.allSatisfy { $0.isASCIIDigit || $0.isASCIILetter || "-_.".contains($0) } })
        else { throw UpdaterError.invalidConfiguration("repository must look like \"owner/name\", got \"\(repository)\"") }
        guard !assetName.isEmpty else {
            throw UpdaterError.invalidConfiguration("assetName is empty: this process has no CFBundleExecutable, so pass assetName explicitly")
        }
        guard !assetName.contains("/"), assetName != ".", assetName != ".." else {
            throw UpdaterError.invalidConfiguration("assetName must be a plain file name, got \"\(assetName)\"")
        }
        let withoutPlaceholders = Self.placeholders.reduce(assetName) { $0.replacingOccurrences(of: $1, with: "") }
        guard !withoutPlaceholders.contains("{"), !withoutPlaceholders.contains("}") else {
            throw UpdaterError.invalidConfiguration("assetName \"\(assetName)\" has an unknown placeholder; use {version} or {tag}")
        }
        guard maxPages >= 1 else { throw UpdaterError.invalidConfiguration("maxPages must be at least 1") }
        return self
    }

    private static let placeholders = ["{version}", "{tag}"]

    /// `assetName` with `{version}` and `{tag}` filled in for a tag that starts with `tagPrefix`.
    func assetName(forTag tag: String) -> String {
        assetName
            .replacingOccurrences(of: "{version}", with: String(tag.dropFirst(tagPrefix.count)))
            .replacingOccurrences(of: "{tag}", with: tag)
    }

    func version(fromTag tag: String) -> SemanticVersion? {
        guard tag.hasPrefix(tagPrefix) else { return nil }
        return SemanticVersion(String(tag.dropFirst(tagPrefix.count)))
    }
}
