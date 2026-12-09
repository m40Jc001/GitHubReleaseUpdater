import XCTest
@testable import GitHubReleaseUpdater

final class DownloaderTests: XCTestCase {
    private var dir: URL!
    private let asset = URL(string: "https://github.com/o/r/releases/download/v1.1.0/Demo.zip")!
    private let cdn = URL(string: "https://objects.githubusercontent.com/asset/1")!

    override func setUpWithError() throws { dir = try Fixture.tempDirectory(name) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func download(_ url: URL, maxBytes: Int64 = 1 << 20, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        let dest = dir.appendingPathComponent("out.zip")
        try await AssetDownloader(destination: dest, maxBytes: maxBytes, configuration: MockURLProtocol.configuration,
                                  onProgress: progress).download(url)
        return dest
    }

    func test_follows_redirect_to_github_cdn_and_reports_progress() async throws {
        let body = Data(repeating: 7, count: 4096)
        MockURLProtocol.set([asset.absoluteString: .redirect(to: cdn), cdn.absoluteString: .data(status: 200, body: body)])
        let reported = Locked<[Double]>([])
        let file = try await download(asset) { p in reported.mutate { $0.append(p) } }
        XCTAssertEqual(try Data(contentsOf: file), body)
        XCTAssertEqual(reported.value.last, 1)
        XCTAssertEqual(reported.value, reported.value.sorted(), "progress never goes backwards")
    }

    func test_download_larger_than_listed_size_is_refused() async throws {
        MockURLProtocol.set([asset.absoluteString: .data(status: 200, body: Data(repeating: 1, count: 4096))])
        await assertThrowsUpdaterError({ _ = try await self.download(self.asset, maxBytes: 4095) }) { $0 == .downloadTooLarge(limit: 4095) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("out.zip").path))
    }

    func test_download_of_exactly_listed_size_succeeds() async throws {
        MockURLProtocol.set([asset.absoluteString: .data(status: 200, body: Data(repeating: 1, count: 4096))])
        let file = try await download(asset, maxBytes: 4096)
        XCTAssertEqual(try Data(contentsOf: file).count, 4096)
    }

    func test_redirect_to_other_host_is_refused_and_not_fetched() async throws {
        let evil = URL(string: "https://evil.example/Demo.zip")!
        MockURLProtocol.set([asset.absoluteString: .redirect(to: evil), evil.absoluteString: .data(status: 200, body: Data("bad".utf8))])
        await assertThrowsUpdaterError({ _ = try await self.download(self.asset) }) { $0 == .untrustedURL(evil.absoluteString) }
        XCTAssertFalse(MockURLProtocol.requested.contains(evil), "the untrusted host must not be contacted")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("out.zip").path))
    }

    func test_redirect_to_plain_http_is_refused() async throws {
        let http = URL(string: "http://objects.githubusercontent.com/asset/1")!
        MockURLProtocol.set([asset.absoluteString: .redirect(to: http)])
        await assertThrowsUpdaterError({ _ = try await self.download(self.asset) }) { $0 == .untrustedURL(http.absoluteString) }
    }

    func test_http_error_is_reported() async throws {
        MockURLProtocol.set([asset.absoluteString: .data(status: 404, body: Data())])
        await assertThrowsUpdaterError({ _ = try await self.download(self.asset) }) {
            if case .http(status: 404, _) = $0 { return true } else { return false }
        }
    }

    func test_untrusted_start_url_is_refused_without_request() async throws {
        MockURLProtocol.set([:])
        await assertThrowsUpdaterError({ _ = try await self.download(URL(string: "https://example.com/Demo.zip")!) }) {
            if case .untrustedURL = $0 { return true } else { return false }
        }
        XCTAssertTrue(MockURLProtocol.requested.isEmpty)
    }
}

final class InstallTests: XCTestCase {
    private var dir: URL!
    private var installed: URL!
    private let assetURL = URL(string: "https://github.com/o/r/releases/download/v1.1.0/Demo.zip")!

    override func setUpWithError() throws {
        dir = try Fixture.tempDirectory(name)
        let apps = dir.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        installed = try Fixture.makeApp(in: apps, version: "1.0.0")
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func updater(appURL: URL? = nil, assetName: String = "Demo.zip") -> GitHubUpdater {
        let config = UpdaterConfiguration(repository: "o/r", assetName: assetName)
        return GitHubUpdater(configuration: config, appURL: appURL ?? installed, bundleIdentifier: "com.example.demo",
                             client: GitHubReleaseClient(configuration: config, session: URLSession(configuration: MockURLProtocol.configuration)),
                             downloadConfiguration: MockURLProtocol.configuration)
    }

    private func publish(version: String, bundleID: String = "com.example.demo",
                         uploadedName: String = "Demo.zip", configuredName: String = "Demo.zip") throws -> AvailableUpdate {
        let staging = dir.appendingPathComponent("release-\(UUID().uuidString)/Demo", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try Fixture.makeApp(in: staging, bundleID: bundleID, version: version)
        let zip = dir.appendingPathComponent("Demo-\(UUID().uuidString).zip")
        try Fixture.zip(staging, to: zip)
        let sha = try Fixture.sha(zip)
        let releases = """
        [{"tag_name":"v\(version)","draft":false,"prerelease":false,"body":"notes","html_url":"https://github.com/o/r/releases/tag/v\(version)",
          "assets":[{"name":"\(uploadedName)","browser_download_url":"\(assetURL.absoluteString)","size":\(try Data(contentsOf: zip).count),"digest":"sha256:\(sha)"}]}]
        """
        MockURLProtocol.set([
            "https://api.github.com/repos/o/r/releases?per_page=100&page=1": .data(status: 200, body: Data(releases.utf8)),
            assetURL.absoluteString: .data(status: 200, body: try Data(contentsOf: zip)),
        ])
        return try XCTUnwrap(ReleaseSelector.latest(
            from: try JSONDecoder.snake.decode([GitHubRelease].self, from: Data(releases.utf8)),
            configuration: UpdaterConfiguration(repository: "o/r", assetName: configuredName)))
    }

    private func leftovers() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: installed.deletingLastPathComponent().path).filter { $0.hasPrefix(".") }
    }

    func test_check_reports_newer_release() async throws {
        _ = try publish(version: "1.1.0")
        let update = try await updater().checkForUpdate()
        XCTAssertEqual(update?.tag, "v1.1.0")
        XCTAssertEqual(update?.releaseNotes, "notes")
    }

    func test_check_returns_nil_when_up_to_date() async throws {
        _ = try publish(version: "1.0.0")
        let update = try await updater().checkForUpdate()
        XCTAssertNil(update)
    }

    func test_install_replaces_app_and_cleans_up() async throws {
        let update = try publish(version: "1.1.0")
        try await updater().install(update)
        XCTAssertEqual(try updater().installedVersion(), SemanticVersion("1.1.0"))
        XCTAssertEqual(try leftovers(), [], "work folder removed")
    }

    func test_versioned_asset_name_is_found_and_installed() async throws {
        _ = try publish(version: "1.1.0", uploadedName: "Demo-1.1.0.zip", configuredName: "Demo-{version}.zip")
        let u = updater(assetName: "Demo-{version}.zip")
        let checked = try await u.checkForUpdate()
        let update = try XCTUnwrap(checked)
        try await u.install(update)
        XCTAssertEqual(try updater().installedVersion(), SemanticVersion("1.1.0"))
        XCTAssertEqual(try leftovers(), [], "work folder removed")
    }

    func test_failed_install_leaves_installed_app_untouched() async throws {
        let update = try publish(version: "1.1.0", bundleID: "com.attacker.app")
        await assertThrowsUpdaterError({ try await self.updater().install(update) }) {
            if case .bundleIdentifierMismatch = $0 { return true } else { return false }
        }
        XCTAssertEqual(try updater().installedVersion(), SemanticVersion("1.0.0"))
        XCTAssertEqual(try leftovers(), [], "work folder removed after failure")
    }

    func test_checksum_from_release_is_enforced_end_to_end() async throws {
        let real = try publish(version: "1.1.0")
        let forged = AvailableUpdate(tag: real.tag, version: real.version, downloadURL: real.downloadURL, size: real.size,
                                     sha256: String(repeating: "0", count: 64), releaseNotes: nil, releasePage: nil)
        await assertThrowsUpdaterError({ try await self.updater().install(forged) }) {
            if case .checksumMismatch = $0 { return true } else { return false }
        }
        XCTAssertEqual(try updater().installedVersion(), SemanticVersion("1.0.0"))
    }

    func test_install_refuses_same_version() async throws {
        let update = try publish(version: "1.0.0")
        await assertThrowsUpdaterError({ try await self.updater().install(update) }) {
            $0 == .notNewer(installed: "1.0.0", offered: "1.0.0")
        }
        XCTAssertEqual(MockURLProtocol.requested.filter { $0 == self.assetURL }, [], "nothing downloaded")
    }

    func test_install_refuses_older_version() async throws {
        let update = try publish(version: "0.9.0")
        await assertThrowsUpdaterError({ try await self.updater().install(update) }) {
            $0 == .notNewer(installed: "1.0.0", offered: "0.9.0")
        }
        XCTAssertEqual(try updater().installedVersion(), SemanticVersion("1.0.0"))
    }

    func test_check_up_to_date_does_not_need_digest() async throws {
        let releases = """
        [{"tag_name":"v1.0.0","draft":false,"prerelease":false,"assets":[{"name":"Demo.zip","browser_download_url":"\(assetURL.absoluteString)","size":1,"digest":null}]}]
        """
        MockURLProtocol.set(["https://api.github.com/repos/o/r/releases?per_page=100&page=1": .data(status: 200, body: Data(releases.utf8))])
        let update = try await updater().checkForUpdate()
        XCTAssertNil(update, "an old release without digest is not an error when nothing newer exists")
    }

    func test_install_validates_asset_name_before_writing() async throws {
        let real = try publish(version: "1.1.0")
        let config = UpdaterConfiguration(repository: "o/r", assetName: "../Escaped.zip")
        let u = GitHubUpdater(configuration: config, appURL: installed, bundleIdentifier: "com.example.demo",
                              client: GitHubReleaseClient(configuration: config, session: URLSession(configuration: MockURLProtocol.configuration)),
                              downloadConfiguration: MockURLProtocol.configuration)
        await assertThrowsUpdaterError({ try await u.install(real) }) {
            if case .invalidConfiguration = $0 { return true } else { return false }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: installed.deletingLastPathComponent().appendingPathComponent("Escaped.zip").path))
        XCTAssertEqual(MockURLProtocol.requested.filter { $0 == self.assetURL }, [], "nothing downloaded")
    }

    func test_translocated_app_is_refused() async throws {
        let translocated = dir.appendingPathComponent("AppTranslocation/ABC/d/Demo.app")
        XCTAssertThrowsUpdaterError(try updater(appURL: translocated).checkCanReplaceApp()) {
            if case .appTranslocated = $0 { return true } else { return false }
        }
    }

    func test_non_bundle_path_is_refused() {
        XCTAssertThrowsUpdaterError(try updater(appURL: URL(fileURLWithPath: "/usr/local/bin/tool")).checkCanReplaceApp()) {
            if case .invalidConfiguration = $0 { return true } else { return false }
        }
    }

    func test_leftover_work_directories_removed() throws {
        let u = updater()
        let stale = installed.deletingLastPathComponent().appendingPathComponent(u.workDirectoryPrefix + "old")
        try FileManager.default.createDirectory(at: stale, withIntermediateDirectories: true)
        XCTAssertEqual(u.removeLeftoverWorkDirectories().map(\.lastPathComponent), [stale.lastPathComponent])
        XCTAssertTrue(FileManager.default.fileExists(atPath: installed.path), "the app itself stays")
    }

    func test_relaunch_script_takes_path_as_argument_not_code() throws {
        let marker = dir.appendingPathComponent("pwned")
        let hostile = "/tmp/x\"; touch \"\(marker.path)\"; echo \""
        var args = Relauncher.waitThenOpenArguments(pid: 999_999, appPath: hostile)
        args[1] = args[1].replacingOccurrences(of: "/usr/bin/open", with: "/usr/bin/true")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "app path must never be executed as shell code")
    }
}

final class Locked<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: T
    init(_ value: T) { _value = value }
    var value: T { lock.locked { _value } }
    func mutate(_ body: (inout T) -> Void) { lock.locked { body(&_value) } }
}

extension JSONDecoder {
    static var snake: JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }
}
