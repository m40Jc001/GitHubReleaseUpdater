import XCTest
@testable import GitHubReleaseUpdater

final class RepositoryPinTests: XCTestCase {
    private var dir: URL!
    private var installed: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        dir = try Fixture.tempDirectory(name)
        let apps = dir.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: apps, withIntermediateDirectories: true)
        installed = try Fixture.makeApp(in: apps, version: "1.0.0")
        suiteName = "GitHubReleaseUpdaterTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: dir)
    }

    private func updater(repository: String = "o/r") -> GitHubUpdater {
        let config = UpdaterConfiguration(repository: repository, assetName: "Demo.zip")
        return GitHubUpdater(configuration: config, appURL: installed, bundleIdentifier: "com.example.demo",
                             client: GitHubReleaseClient(configuration: config,
                                                         session: URLSession(configuration: MockURLProtocol.configuration),
                                                         pins: RepositoryPins(defaults: defaults)),
                             downloadConfiguration: MockURLProtocol.configuration)
    }

    private func repoURL(_ repository: String) -> String { "https://api.github.com/repos/\(repository)" }
    private func releasesURL(_ repository: String) -> String { "https://api.github.com/repos/\(repository)/releases?per_page=100&page=1" }

    private func releasesBody(_ repository: String) -> Data {
        Data("""
        [{"tag_name":"v1.1.0","draft":false,"prerelease":false,
          "assets":[{"name":"Demo.zip","browser_download_url":"https://github.com/\(repository)/releases/download/v1.1.0/Demo.zip","size":10,"digest":"sha256:\(String(repeating: "a", count: 64))"}]}]
        """.utf8)
    }

    private func serve(repository: String = "o/r", repoRoute: MockURLProtocol.Route) {
        MockURLProtocol.set([
            repoURL(repository): repoRoute,
            releasesURL(repository): .data(status: 200, body: releasesBody(repository)),
        ])
    }

    private func repo(id: Int) -> MockURLProtocol.Route { .data(status: 200, body: Data(#"{"id":\#(id)}"#.utf8)) }

    private func pinned(_ repository: String = "o/r") -> Any? { defaults.object(forKey: RepositoryPins.key(for: repository)) }

    private func releasesWereRequested(_ repository: String = "o/r") -> Bool {
        MockURLProtocol.requested.contains { $0.absoluteString == releasesURL(repository) }
    }

    private func isRepositoryRefusal(_ error: UpdaterError) -> Bool {
        if case .untrustedURL = error { return true } else { return false }
    }

    func test_first_check_pins_repository_id() async throws {
        serve(repoRoute: repo(id: 111))
        let update = try await updater().checkForUpdate()
        XCTAssertEqual(update?.tag, "v1.1.0")
        XCTAssertEqual(pinned() as? Int, 111)
    }

    func test_same_id_on_later_check_proceeds() async throws {
        serve(repoRoute: repo(id: 111))
        _ = try await updater().checkForUpdate()
        let update = try await updater().checkForUpdate()
        XCTAssertEqual(update?.tag, "v1.1.0")
    }

    func test_changed_id_refuses_without_fetching_releases() async throws {
        serve(repoRoute: repo(id: 111))
        _ = try await updater().checkForUpdate()
        serve(repoRoute: repo(id: 999))
        await assertThrowsUpdaterError({ _ = try await self.updater().checkForUpdate() }, "", isRepositoryRefusal)
        XCTAssertFalse(releasesWereRequested(), "release list must not be read from a repository with another ID")
        XCTAssertFalse(MockURLProtocol.requested.contains { $0.host == "github.com" }, "nothing downloaded")
    }

    func test_changed_id_does_not_overwrite_pin() async throws {
        serve(repoRoute: repo(id: 111))
        _ = try await updater().checkForUpdate()
        serve(repoRoute: repo(id: 999))
        await assertThrowsUpdaterError({ _ = try await self.updater().checkForUpdate() }, "", isRepositoryRefusal)
        await assertThrowsUpdaterError({ _ = try await self.updater().checkForUpdate() }, "second check", isRepositoryRefusal)
        XCTAssertEqual(pinned() as? Int, 111)
    }

    func test_pin_survives_new_updater_instance() async throws {
        let first = updater()
        serve(repoRoute: repo(id: 111))
        _ = try await first.checkForUpdate()
        let second = updater()
        serve(repoRoute: repo(id: 999))
        await assertThrowsUpdaterError({ _ = try await second.checkForUpdate() }, "", isRepositoryRefusal)
    }

    func test_latest_release_is_also_guarded() async throws {
        serve(repoRoute: repo(id: 111))
        _ = try await updater().checkForUpdate()
        serve(repoRoute: repo(id: 999))
        await assertThrowsUpdaterError({ _ = try await self.updater().latestRelease() }, "", isRepositoryRefusal)
        XCTAssertFalse(releasesWereRequested())
        XCTAssertEqual(try updater().installedVersion(), SemanticVersion("1.0.0"))
    }

    func test_repo_lookup_failure_fails_fast_and_stores_nothing() async throws {
        let cases: [(name: String, route: MockURLProtocol.Route)] = [
            ("not_found", .data(status: 404, body: Data())),
            ("server_error", .data(status: 500, body: Data())),
            ("rate_limited", .data(status: 403, body: Data(), headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "0"])),
        ]
        for c in cases {
            serve(repoRoute: c.route)
            do {
                _ = try await updater().checkForUpdate()
                XCTFail("\(c.name): check succeeded, want an error")
            } catch {}
            XCTAssertNil(pinned(), "\(c.name): stored \(String(describing: pinned())), want nothing")
            XCTAssertFalse(releasesWereRequested(), "\(c.name): release list was requested")
        }
    }

    func test_malformed_id_is_rejected() async throws {
        let cases: [(name: String, body: String)] = [
            ("missing_id", #"{"name":"r"}"#),
            ("string_id", #"{"id":"111"}"#),
            ("zero_id", #"{"id":0}"#),
            ("negative_id", #"{"id":-5}"#),
        ]
        for c in cases {
            serve(repoRoute: .data(status: 200, body: Data(c.body.utf8)))
            do {
                _ = try await updater().checkForUpdate()
                XCTFail("\(c.name): body=\(c.body) accepted, want an error")
            } catch let error as UpdaterError {
                XCTAssertTrue(isRepositoryRefusal(error), "\(c.name): body=\(c.body) got \(error)")
            }
            XCTAssertNil(pinned(), "\(c.name): body=\(c.body) stored \(String(describing: pinned()))")
            XCTAssertFalse(releasesWereRequested(), "\(c.name): release list was requested")
        }
    }

    func test_unreadable_stored_pin_refuses_and_is_kept() async throws {
        defaults.set("111", forKey: RepositoryPins.key(for: "o/r"))
        serve(repoRoute: repo(id: 111))
        await assertThrowsUpdaterError({ _ = try await self.updater().checkForUpdate() }, "", isRepositoryRefusal)
        XCTAssertEqual(pinned() as? String, "111")
        XCTAssertFalse(releasesWereRequested())
    }

    func test_rename_redirect_with_same_id_proceeds() async throws {
        serve(repoRoute: repo(id: 111))
        _ = try await updater().checkForUpdate()
        MockURLProtocol.set([
            repoURL("o/r"): .redirect(to: URL(string: repoURL("o/new"))!),
            repoURL("o/new"): repo(id: 111),
            releasesURL("o/r"): .data(status: 200, body: releasesBody("o/r")),
        ])
        let update = try await updater().checkForUpdate()
        XCTAssertEqual(update?.tag, "v1.1.0")
    }

    func test_pin_key_is_case_insensitive() async throws {
        serve(repository: "O/R", repoRoute: repo(id: 111))
        _ = try await updater(repository: "O/R").checkForUpdate()
        serve(repository: "o/r", repoRoute: repo(id: 999))
        await assertThrowsUpdaterError({ _ = try await self.updater(repository: "o/r").checkForUpdate() }, "", isRepositoryRefusal)
        XCTAssertEqual(pinned("o/r") as? Int, 111)
    }

    func test_different_repository_has_its_own_pin() async throws {
        serve(repository: "o/r", repoRoute: repo(id: 111))
        _ = try await updater(repository: "o/r").checkForUpdate()
        serve(repository: "o/r2", repoRoute: repo(id: 222))
        let update = try await updater(repository: "o/r2").checkForUpdate()
        XCTAssertEqual(update?.tag, "v1.1.0")
        XCTAssertEqual(pinned("o/r") as? Int, 111)
        XCTAssertEqual(pinned("o/r2") as? Int, 222)
    }

    func test_client_without_pins_does_not_look_up_repository() async throws {
        serve(repoRoute: repo(id: 111))
        let config = UpdaterConfiguration(repository: "o/r", assetName: "Demo.zip")
        _ = try await GitHubReleaseClient(configuration: config, session: URLSession(configuration: MockURLProtocol.configuration)).allReleases()
        XCTAssertFalse(MockURLProtocol.requested.contains { $0.absoluteString == repoURL("o/r") })
    }
}
