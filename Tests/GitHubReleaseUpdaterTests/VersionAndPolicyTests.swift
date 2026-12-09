import XCTest
@testable import GitHubReleaseUpdater

final class SemanticVersionTests: XCTestCase {
    func test_parse_accepts_and_normalizes() {
        let cases: [(name: String, input: String, want: String)] = [
            ("three_components", "1.4.2", "1.4.2"),
            ("two_components_pad_patch", "1.4", "1.4.0"),
            ("one_component_pads_minor_and_patch", "7", "7.0.0"),
            ("zero_is_allowed", "0.0.1", "0.0.1"),
            ("prerelease_identifiers", "1.5.0-beta.2", "1.5.0-beta.2"),
            ("build_metadata_ignored", "1.5.0+abc.7", "1.5.0"),
            ("prerelease_and_build", "2.0.0-rc.1+sha.5", "2.0.0-rc.1"),
        ]
        for tc in cases {
            XCTAssertEqual(SemanticVersion(tc.input)?.description, tc.want, "\(tc.name): input=\(tc.input)")
        }
    }

    func test_parse_rejects_malformed() {
        let cases: [(name: String, input: String)] = [
            ("empty", ""), ("leading_v", "v1.2.3"), ("four_components", "1.2.3.4"),
            ("leading_zero", "01.2.3"), ("empty_component", "1..3"), ("trailing_dot", "1.2."),
            ("negative", "-1.2.3"), ("letters_in_core", "1.2a.3"), ("empty_prerelease", "1.2.3-"),
            ("empty_prerelease_identifier", "1.2.3-beta..1"), ("prerelease_numeric_leading_zero", "1.2.3-01"),
            ("empty_build", "1.2.3+"), ("space", "1.2 .3"), ("overflow", "1234567890.0.0"),
        ]
        for tc in cases {
            XCTAssertNil(SemanticVersion(tc.input), "\(tc.name): input=\(tc.input) should not parse")
        }
    }

    func test_ordering_follows_semver_precedence() {
        let ascending = ["1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta", "1.0.0-beta.2",
                         "1.0.0-beta.11", "1.0.0-rc.1", "1.0.0", "1.0.1", "1.2.0", "1.10.0", "2.0.0"]
        for (lower, higher) in zip(ascending, ascending.dropFirst()) {
            let a = SemanticVersion(lower)!, b = SemanticVersion(higher)!
            XCTAssertTrue(a < b, "want \(lower) < \(higher)")
            XCTAssertFalse(b < a, "want not \(higher) < \(lower)")
        }
    }

    func test_signed_looking_prerelease_identifier_is_alphanumeric() {
        let numeric = SemanticVersion("1.0.0-alpha.1")!, hyphen = SemanticVersion("1.0.0-alpha.-1")!, plus = SemanticVersion("1.0.0-alpha.+1")
        XCTAssertTrue(numeric < hyphen, "\"-1\" is alphanumeric, so it ranks above numeric 1")
        XCTAssertNil(plus, "\"+\" starts build metadata, so \"alpha.\" is left with an empty identifier")
    }

    func test_two_component_version_equals_padded_form() {
        XCTAssertEqual(SemanticVersion("1.4"), SemanticVersion("1.4.0"))
        XCTAssertFalse(SemanticVersion("1.4")! < SemanticVersion("1.4.0")!)
    }
}

final class TrustPolicyTests: XCTestCase {
    func test_trusted_download_urls() {
        let cases: [(name: String, url: String, want: Bool)] = [
            ("github_release", "https://github.com/o/r/releases/download/v1/A.zip", true),
            ("objects_cdn", "https://objects.githubusercontent.com/github-production-release-asset/1", true),
            ("release_assets_cdn", "https://release-assets.githubusercontent.com/x", true),
            ("uppercase_host", "https://GitHub.com/o/r", true),
            ("http_rejected", "http://github.com/o/r", false),
            ("other_host", "https://example.com/A.zip", false),
            ("lookalike_suffix", "https://evilgithub.com/A.zip", false),
            ("lookalike_cdn", "https://githubusercontent.com.evil.io/A.zip", false),
            ("bare_cdn_domain", "https://githubusercontent.com/A.zip", false),
            ("subdomain_of_github", "https://api.github.com/x", false),
            ("file_scheme", "file:///tmp/A.zip", false),
        ]
        for tc in cases {
            XCTAssertEqual(TrustPolicy.isTrustedDownloadURL(URL(string: tc.url)!), tc.want, "\(tc.name): url=\(tc.url)")
        }
    }

    func test_digest_parsing() {
        let hex = String(repeating: "ab", count: 32)
        let cases: [(name: String, digest: String?, want: String?)] = [
            ("valid", "sha256:\(hex)", hex),
            ("uppercase_hex_lowercased", "sha256:\(hex.uppercased())", hex),
            ("nil", nil, nil),
            ("other_algorithm", "sha512:\(hex)", nil),
            ("too_short", "sha256:abc", nil),
            ("non_hex", "sha256:" + String(repeating: "zz", count: 32), nil),
            ("missing_prefix", hex, nil),
        ]
        for tc in cases {
            XCTAssertEqual(TrustPolicy.sha256Hex(fromDigest: tc.digest), tc.want, "\(tc.name): digest=\(tc.digest ?? "nil")")
        }
    }
}

final class ConfigurationTests: XCTestCase {
    func test_repository_validation() {
        let cases: [(name: String, repo: String, valid: Bool)] = [
            ("normal", "owner/name", true), ("dots_dashes", "my-org/app.name_2", true),
            ("missing_slash", "owner", false), ("extra_segment", "a/b/c", false), ("empty_owner", "/name", false),
            ("dot_dot", "owner/..", false), ("url", "https://github.com/a/b", false), ("query", "a/b?x=1", false),
            ("space", "a b/c", false), ("non_ascii", "ówner/name", false),
        ]
        for tc in cases {
            let config = UpdaterConfiguration(repository: tc.repo, assetName: "A.zip")
            XCTAssertEqual((try? config.validated()) != nil, tc.valid, "\(tc.name): repo=\(tc.repo)")
        }
    }

    func test_asset_name_placeholder_validation() {
        let cases: [(name: String, assetName: String, valid: Bool)] = [
            ("literal", "Demo.zip", true),
            ("version", "Demo-{version}.zip", true),
            ("tag", "Demo-{tag}-arm64.zip", true),
            ("both", "{tag}-{version}.zip", true),
            ("unknown_placeholder", "Demo-{ver}.zip", false),
            ("unclosed_brace", "Demo-{version.zip", false),
            ("stray_closing_brace", "Demo}.zip", false),
            ("placeholder_with_slash", "{tag}/Demo.zip", false),
        ]
        for tc in cases {
            let config = UpdaterConfiguration(repository: "o/r", assetName: tc.assetName)
            XCTAssertEqual((try? config.validated()) != nil, tc.valid, "\(tc.name): assetName=\(tc.assetName)")
        }
    }

    func test_tag_prefix_controls_version_extraction() {
        let cases: [(name: String, prefix: String, tag: String, want: String?)] = [
            ("default_v", "v", "v1.2.3", "1.2.3"),
            ("default_v_rejects_bare", "v", "1.2.3", nil),
            ("bare_prefix", "", "1.2.3", "1.2.3"),
            ("product_prefix", "gpt-v", "gpt-v1.3.0", "1.3.0"),
            ("product_prefix_rejects_other_product", "gpt-v", "aio-v1.3.0", nil),
            ("v_prefix_rejects_product_tag", "v", "gpt-v1.3.0", nil),
        ]
        for tc in cases {
            let config = UpdaterConfiguration(repository: "o/r", assetName: "A.zip", tagPrefix: tc.prefix)
            XCTAssertEqual(config.version(fromTag: tc.tag)?.description, tc.want, "\(tc.name): prefix=\(tc.prefix) tag=\(tc.tag)")
        }
    }
}
