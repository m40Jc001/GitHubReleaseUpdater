import Foundation

/// Checks GitHub Releases for a newer version of the running app and installs it in place.
///
/// ```swift
/// let updater = GitHubUpdater(configuration: .init(repository: "you/YourApp"))
/// if let update = try await updater.checkForUpdate() {
///     try await updater.install(update) { progress in print(progress) }
///     try updater.relaunch()
///     NSApp.terminate(nil)
/// }
/// ```
///
/// Works for apps signed ad-hoc (`codesign -s -`) as well as with a Developer ID: the download is
/// trusted because its sha256 matches the digest GitHub publishes for the release asset.
public final class GitHubUpdater: @unchecked Sendable {
    public let configuration: UpdaterConfiguration
    /// The `.app` that gets replaced. Defaults to the running app.
    public let appURL: URL
    let bundleIdentifier: String?
    let client: GitHubReleaseClient
    let downloadConfiguration: URLSessionConfiguration

    /// - Parameter defaults: Where the repository ID seen on the first check is remembered.
    public convenience init(configuration: UpdaterConfiguration, defaults: UserDefaults = .standard) {
        self.init(configuration: configuration, appURL: Bundle.main.bundleURL, bundleIdentifier: Bundle.main.bundleIdentifier,
                  client: GitHubReleaseClient(configuration: configuration, pins: RepositoryPins(defaults: defaults)))
    }

    init(configuration: UpdaterConfiguration, appURL: URL, bundleIdentifier: String?,
         client: GitHubReleaseClient? = nil, downloadConfiguration: URLSessionConfiguration = .ephemeral) {
        self.configuration = configuration
        self.appURL = appURL.standardizedFileURL
        self.bundleIdentifier = bundleIdentifier
        self.client = client ?? GitHubReleaseClient(configuration: configuration)
        self.downloadConfiguration = downloadConfiguration
    }

    /// `CFBundleShortVersionString` read from disk, not from the cached `Bundle.main`: after an update that
    /// could not relaunch, this already reports the new version.
    public func installedVersion() throws -> SemanticVersion {
        let plist = appURL.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf: plist), let string = info["CFBundleShortVersionString"] as? String,
              let version = SemanticVersion(string) else {
            throw UpdaterError.unreadableInstalledVersion(plist.path)
        }
        return version
    }

    /// The newest eligible release, whether or not it is newer than the installed app.
    public func latestRelease() async throws -> AvailableUpdate {
        try ReleaseSelector.latest(from: try await client.allReleases(), configuration: try configuration.validated())
    }

    /// The newest eligible release if it is newer than the installed app, otherwise nil.
    public func checkForUpdate() async throws -> AvailableUpdate? {
        let current = try installedVersion()
        let configuration = try configuration.validated()
        let newest = try ReleaseSelector.newestEligible(from: try await client.allReleases(), configuration: configuration)
        guard current < newest.1 else { return nil }
        return try ReleaseSelector.makeUpdate(newest)
    }

    /// Downloads, verifies and swaps in the new app. The running process keeps using the old code until it relaunches.
    /// On any failure the installed app is left untouched.
    ///
    /// - Parameter progress: Download fraction from 0 to 1, called on a background queue.
    public func install(_ update: AvailableUpdate, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let configuration = try configuration.validated()
        let installed = try installedVersion()
        guard installed < update.version else { throw UpdaterError.notNewer(installed: installed.description, offered: update.version.description) }
        try checkCanReplaceApp()
        let fm = FileManager.default
        // Work next to the app so the final swap stays on one volume and can be atomic.
        let work = appURL.deletingLastPathComponent()
            .appendingPathComponent(workDirectoryPrefix + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: work) }

        let zip = work.appendingPathComponent(configuration.assetName)
        try await AssetDownloader(destination: zip, maxBytes: Int64(update.size), configuration: downloadConfiguration,
                                  onProgress: progress)
            .download(update.downloadURL)
        progress(1)

        let expected = PackageExpectations(sha256: update.sha256, version: update.version, tag: update.tag,
                                           bundleIdentifier: try requiredBundleIdentifier(),
                                           codeRequirement: try CodeSignature.updateRequirement(forInstalledApp: appURL))
        let verified = try PackageVerifier.verify(zip: zip, in: work, expecting: expected)
        _ = try fm.replaceItemAt(appURL, withItemAt: verified.url)
    }

    /// Starts the newly installed app once this process exits. Call `NSApp.terminate(nil)` right after,
    /// unless the strategy is `.launchAgent`, which restarts the process itself.
    public func relaunch(_ strategy: RelaunchStrategy = .reopenApp) throws {
        try Relauncher.relaunch(appURL: appURL, strategy: strategy)
    }

    /// Removes work folders left behind when an earlier update was interrupted (logout, crash, force quit).
    @discardableResult
    public func removeLeftoverWorkDirectories() -> [URL] {
        let fm = FileManager.default
        let parent = appURL.deletingLastPathComponent()
        guard let names = try? fm.contentsOfDirectory(atPath: parent.path) else { return [] }
        return names.filter { $0.hasPrefix(workDirectoryPrefix) }.compactMap { name in
            let url = parent.appendingPathComponent(name)
            return (try? fm.removeItem(at: url)) == nil ? nil : url
        }
    }

    var workDirectoryPrefix: String { "." + appURL.deletingPathExtension().lastPathComponent + "-update-" }

    func checkCanReplaceApp() throws {
        guard appURL.pathExtension == "app" else {
            throw UpdaterError.invalidConfiguration("\(appURL.path) is not an .app bundle; run the app from its bundle to update it")
        }
        if appURL.path.contains("/AppTranslocation/") { throw UpdaterError.appTranslocated(appURL.path) }
        let parent = appURL.deletingLastPathComponent().path
        guard FileManager.default.isWritableFile(atPath: parent) else { throw UpdaterError.notWritable(parent) }
    }

    private func requiredBundleIdentifier() throws -> String {
        guard let bundleIdentifier else {
            throw UpdaterError.invalidConfiguration("the running app has no bundle identifier, so updates cannot be matched to it")
        }
        return bundleIdentifier
    }
}
