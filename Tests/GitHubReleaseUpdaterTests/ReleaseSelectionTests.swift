import XCTest
@testable import GitHubReleaseUpdater

private let hex = String(repeating: "c", count: 64)
private let config = UpdaterConfiguration(repository: "o/r", assetName: "Demo.zip")

private func asset(_ name: String = "Demo.zip", digest: String? = "sha256:\(hex)",
                   url: String = "https://github.com/o/r/releases/download/x/Demo.zip") -> GitHubAsset {
    GitHubAsset(name: name, browserDownloadUrl: URL(string: url)!, size: 10, digest: digest)
}

private func rel(_ tag: String, draft: Bool = false, prerelease: Bool = false, assets: [GitHubAsset] = [asset()]) -> GitHubRelease {
    GitHubRelease(tagName: tag, draft: draft, prerelease: prerelease, assets: assets)
}

final class ReleaseSelectionTests: XCTestCase {
    func test_picks_highest_version_not_first_listed() throws {
        let picked = try ReleaseSelector.latest(from: [rel("v1.2.0"), rel("v1.10.0"), rel("v1.9.9")], configuration: config)
        XCTAssertEqual(picked.tag, "v1.10.0")
        XCTAssertEqual(picked.sha256, hex)
    }

    func test_draft_is_never_offered() throws {
        let picked = try ReleaseSelector.latest(from: [rel("v2.0.0", draft: true), rel("v1.0.0")], configuration: config)
        XCTAssertEqual(picked.tag, "v1.0.0")
    }

    func test_prerelease_flag_skipped_by_default() throws {
        let picked = try ReleaseSelector.latest(from: [rel("v2.0.0", prerelease: true), rel("v1.0.0")], configuration: config)
        XCTAssertEqual(picked.tag, "v1.0.0")
    }

    func test_prerelease_version_in_tag_skipped_even_without_flag() throws {
        let picked = try ReleaseSelector.latest(from: [rel("v2.0.0-beta.1"), rel("v1.0.0")], configuration: config)
        XCTAssertEqual(picked.tag, "v1.0.0")
    }

    func test_prereleases_offered_when_enabled() throws {
        var c = config
        c.includePrereleases = true
        let picked = try ReleaseSelector.latest(from: [rel("v2.0.0-beta.1", prerelease: true), rel("v1.0.0")], configuration: c)
        XCTAssertEqual(picked.tag, "v2.0.0-beta.1")
    }

    func test_release_without_matching_asset_is_skipped() throws {
        let picked = try ReleaseSelector.latest(from: [rel("v2.0.0", assets: [asset("Other.zip")]), rel("v1.0.0")], configuration: config)
        XCTAssertEqual(picked.tag, "v1.0.0")
    }

    func test_other_products_tags_are_ignored() throws {
        let picked = try ReleaseSelector.latest(from: [rel("gpt-v9.0.0"), rel("v1.0.0")], configuration: config)
        XCTAssertEqual(picked.tag, "v1.0.0")
    }

    func test_newest_without_digest_fails_instead_of_offering_older() {
        let releases = [rel("v2.0.0", assets: [asset(digest: nil)]), rel("v1.0.0")]
        XCTAssertThrowsUpdaterError(try ReleaseSelector.latest(from: releases, configuration: config)) {
            $0 == .missingDigest(tag: "v2.0.0", asset: "Demo.zip")
        }
    }

    func test_untrusted_asset_url_fails() {
        let releases = [rel("v2.0.0", assets: [asset(url: "https://example.com/Demo.zip")])]
        XCTAssertThrowsUpdaterError(try ReleaseSelector.latest(from: releases, configuration: config)) {
            if case .untrustedURL = $0 { return true } else { return false }
        }
    }

    func test_nothing_eligible_fails() {
        XCTAssertThrowsUpdaterError(try ReleaseSelector.latest(from: [rel("v1.0.0", draft: true)], configuration: config)) {
            if case .noEligibleRelease = $0 { return true } else { return false }
        }
    }

    func test_evaluate_reports_reason_per_release() {
        let verdicts = ReleaseSelector.evaluate([
            rel("v1.0.0", draft: true), rel("v1.1.0", prerelease: true), rel("latest"),
            rel("v1.2.0", assets: [asset("Other.zip")]),
        ], configuration: config).map(\.verdict)
        XCTAssertEqual(verdicts, [.draft, .prerelease, .tagIsNotAVersion, .missingAsset])
    }
}

final class PaginationTests: XCTestCase {
    private func page(_ count: Int, start: Int) -> [GitHubRelease] {
        (0..<count).map { rel("v1.0.\(start + $0)") }
    }

    func test_stops_after_short_page() async throws {
        var asked: [Int] = []
        let all = try await GitHubReleaseClient.paginate(maxPages: 10, pageSize: 3) { page, size in
            asked.append(page)
            return page == 1 ? self.page(size, start: 0) : self.page(1, start: 3)
        }
        XCTAssertEqual(asked, [1, 2])
        XCTAssertEqual(all.count, 4)
    }

    func test_full_page_reads_next_and_finds_release_on_page_two() async throws {
        let all = try await GitHubReleaseClient.paginate(maxPages: 10, pageSize: 2) { page, _ in
            switch page {
            case 1: return [rel("gpt-v1.0.0"), rel("gpt-v1.1.0")]
            case 2: return [rel("v3.0.0")]
            default: return []
            }
        }
        XCTAssertEqual(try ReleaseSelector.latest(from: all, configuration: config).tag, "v3.0.0")
    }

    func test_respects_max_pages() async throws {
        var asked = 0
        _ = try await GitHubReleaseClient.paginate(maxPages: 3, pageSize: 1) { page, size in
            asked += 1
            return self.page(size, start: page)
        }
        XCTAssertEqual(asked, 3)
    }

    func test_rate_limit_detection() {
        let url = URL(string: "https://api.github.com/x")!
        func response(_ status: Int, _ headers: [String: String]) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        }
        XCTAssertEqual(GitHubReleaseClient.rateLimit(response(403, ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1700000000"])),
                       .rateLimited(resetsAt: Date(timeIntervalSince1970: 1_700_000_000)))
        XCTAssertEqual(GitHubReleaseClient.rateLimit(response(429, [:])), .rateLimited(resetsAt: nil))
        XCTAssertNil(GitHubReleaseClient.rateLimit(response(403, ["X-RateLimit-Remaining": "12"])), "403 with quota left is a plain HTTP error")
        XCTAssertNil(GitHubReleaseClient.rateLimit(response(200, ["X-RateLimit-Remaining": "0"])))
    }

    func test_secondary_rate_limit_uses_retry_after() {
        let url = URL(string: "https://api.github.com/x")!
        let now = Date(timeIntervalSince1970: 1_000)
        let limited = HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: ["Retry-After": "60", "X-RateLimit-Remaining": "40"])!
        XCTAssertEqual(GitHubReleaseClient.rateLimit(limited, now: now), .rateLimited(resetsAt: Date(timeIntervalSince1970: 1_060)))
        let tooMany = HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: ["Retry-After": "5", "X-RateLimit-Reset": "9999"])!
        XCTAssertEqual(GitHubReleaseClient.rateLimit(tooMany, now: now), .rateLimited(resetsAt: Date(timeIntervalSince1970: 1_005)), "Retry-After wins over the reset time")
    }
}
