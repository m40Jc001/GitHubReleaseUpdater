import Foundation
import GitHubReleaseUpdater

let usage = """
updater-doctor: check that a GitHub repository's releases work with GitHubReleaseUpdater.

USAGE
  swift run updater-doctor --repo OWNER/NAME --asset APP.zip [options]

OPTIONS
  --repo OWNER/NAME     Repository that publishes the releases (required)
  --asset NAME.zip      Asset file name the app downloads (required); may contain
                        {version} or {tag}, e.g. 'MyApp-{version}.zip'
  --tag-prefix TEXT     Text before the version in tags (default: v)
  --prereleases         Also consider pre-releases
  --bundle-id ID        Bundle identifier the app inside the zip must have
  --team-id ID          Team ID the app must be signed with (omit for ad-hoc signed apps)
  --download            Also download the newest release and run every install check on it
  -h, --help            Show this help

Set GITHUB_TOKEN to avoid the 60 requests/hour limit for unauthenticated calls.
"""

struct Options {
    var repo: String?
    var asset: String?
    var tagPrefix = "v"
    var prereleases = false
    var bundleID: String?
    var teamID: String?
    var download = false
}

func parse(_ args: [String]) -> Options? {
    var options = Options()
    var i = 0
    func value() -> String? {
        i += 1
        return i < args.count ? args[i] : nil
    }
    while i < args.count {
        switch args[i] {
        case "--repo": options.repo = value()
        case "--asset": options.asset = value()
        case "--tag-prefix": guard let v = value() else { return nil }; options.tagPrefix = v
        case "--prereleases": options.prereleases = true
        case "--bundle-id": options.bundleID = value()
        case "--team-id": options.teamID = value()
        case "--download": options.download = true
        case "-h", "--help": return nil
        default:
            FileHandle.standardError.write(Data("unknown option \(args[i])\n".utf8))
            return nil
        }
        i += 1
    }
    return options
}

func ok(_ s: String) { print("  ✓ \(s)") }
func fail(_ s: String) { print("  ✗ \(s)") }
func note(_ s: String) { print("    \(s)") }

func describe(_ verdict: ReleaseSelector.Verdict, prefix: String) -> String {
    switch verdict {
    case .eligible(let version, _): return "eligible (version \(version))"
    case .draft: return "skipped: draft"
    case .prerelease: return "skipped: pre-release (use --prereleases to include)"
    case .tagIsNotAVersion: return "skipped: tag is not \"\(prefix)\" followed by a version like 1.2.3"
    case .missingAsset(let expected): return "skipped: no asset named \(expected)"
    }
}

func run(_ options: Options) async -> Int32 {
    guard let repo = options.repo, let asset = options.asset else {
        print(usage)
        return 2
    }
    let config = UpdaterConfiguration(repository: repo, assetName: asset, tagPrefix: options.tagPrefix,
                                      includePrereleases: options.prereleases)
    let token = ProcessInfo.processInfo.environment["GITHUB_TOKEN"].flatMap { $0.isEmpty ? nil : $0 }
    let client = GitHubReleaseClient(configuration: config, token: token)

    print("Releases of \(repo)")
    let releases: [GitHubRelease]
    do {
        releases = try await client.allReleases()
    } catch {
        fail(error.localizedDescription)
        return 1
    }
    ok("read \(releases.count) release(s)")
    for (release, verdict) in ReleaseSelector.evaluate(releases, configuration: config).prefix(15) {
        note("\(release.tagName): \(describe(verdict, prefix: options.tagPrefix))")
    }

    print("\nNewest eligible release")
    let update: AvailableUpdate
    do {
        update = try ReleaseSelector.latest(from: releases, configuration: config)
    } catch {
        fail(error.localizedDescription)
        return 1
    }
    ok("\(update.tag) → version \(update.version)")
    ok("sha256 digest \(update.sha256)")
    ok("download URL is on GitHub: \(update.downloadURL.absoluteString)")

    guard options.download else {
        print("\nAll release checks passed. Add --download to also verify the package contents.")
        return 0
    }

    print("\nPackage contents")
    let work = FileManager.default.temporaryDirectory.appendingPathComponent("updater-doctor-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: work) }
    do {
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let zip = work.appendingPathComponent(asset)
        try await ReleaseDownload.download(update, to: zip)
        ok("downloaded \(ByteCountFormatter.string(fromByteCount: Int64(update.size), countStyle: .file))")
        let expected = PackageExpectations(sha256: update.sha256, version: update.version, tag: update.tag,
                                           bundleIdentifier: options.bundleID,
                                           codeRequirement: options.teamID.map(PackageExpectations.requirement(teamIdentifier:)))
        let app = try PackageVerifier.verify(zip: zip, in: work, expecting: expected)
        ok("sha256 matches, no unsafe paths, no symlinks leading outside the app")
        ok("\(app.url.lastPathComponent): version \(app.shortVersion), bundle id \(app.bundleIdentifier)")
        ok("code signature valid, team: \(app.teamIdentifier ?? "none (ad-hoc)")")
        if options.bundleID == nil { note("tip: pass --bundle-id \(app.bundleIdentifier) to check it too") }
    } catch {
        fail(error.localizedDescription)
        return 1
    }
    print("\nAll checks passed. Apps using GitHubReleaseUpdater can install \(update.tag).")
    return 0
}

guard let options = parse(Array(CommandLine.arguments.dropFirst())) else {
    print(usage)
    exit(2)
}
exit(await run(options))
