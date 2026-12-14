import XCTest
@testable import GitHubReleaseUpdater

final class PackageVerifierTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws { dir = try Fixture.tempDirectory(name) }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    /// Release layout used by most projects: Demo.zip → Demo/Demo.app
    private func releaseZip(version: String = "1.1.0", bundleID: String = "com.example.demo",
                            executable: Fixture.Executable = .machO, minimumSystemVersion: String? = nil,
                            prepare: (URL) throws -> Void = { _ in }) throws -> URL {
        let staging = dir.appendingPathComponent("staging/Demo", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let app = try Fixture.makeApp(in: staging, bundleID: bundleID, version: version, executable: executable,
                                      minimumSystemVersion: minimumSystemVersion)
        try prepare(app)
        let zip = dir.appendingPathComponent("Demo.zip")
        try Fixture.zip(staging, to: zip)
        return zip
    }

    private func work() throws -> URL {
        let w = dir.appendingPathComponent("work-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: w, withIntermediateDirectories: true)
        return w
    }

    func test_valid_package_passes_and_reports_app() throws {
        let zip = try releaseZip()
        let app = try PackageVerifier.verify(zip: zip, in: try work(), expecting: Fixture.expectations(sha: try Fixture.sha(zip)))
        XCTAssertEqual(app.url.lastPathComponent, "Demo.app")
        XCTAssertEqual(app.bundleIdentifier, "com.example.demo")
        XCTAssertEqual(app.shortVersion, "1.1.0")
        XCTAssertNil(app.teamIdentifier, "ad-hoc signature has no team")
    }

    func test_app_at_archive_top_level_is_found() throws {
        let staging = dir.appendingPathComponent("flat", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let zip = dir.appendingPathComponent("Flat.zip")
        try Fixture.zip(try Fixture.makeApp(in: staging), to: zip)
        XCTAssertNoThrow(try PackageVerifier.verify(zip: zip, in: try work(), expecting: Fixture.expectations(sha: try Fixture.sha(zip))))
    }

    func test_checksum_mismatch_rejected_before_extracting() throws {
        let zip = try releaseZip()
        let w = try work()
        XCTAssertThrowsUpdaterError(try PackageVerifier.verify(zip: zip, in: w, expecting: Fixture.expectations(sha: String(repeating: "0", count: 64)))) {
            if case .checksumMismatch = $0 { return true } else { return false }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: w.appendingPathComponent("extracted").path), "nothing may be extracted")
    }

    func test_entry_with_dot_dot_rejected() throws {
        let zip = dir.appendingPathComponent("evil.zip")
        try Fixture.zipWithEntry(named: "Demo/../../escape.txt", to: zip)
        XCTAssertThrowsUpdaterError(try PackageVerifier.checkEntryNames(of: zip)) {
            if case .unsafeArchive = $0 { return true } else { return false }
        }
    }

    func test_absolute_entry_rejected() throws {
        let zip = dir.appendingPathComponent("abs.zip")
        try Fixture.zipWithEntry(named: "/tmp/escape.txt", to: zip)
        XCTAssertThrowsUpdaterError(try PackageVerifier.checkEntryNames(of: zip)) {
            if case .unsafeArchive = $0 { return true } else { return false }
        }
    }

    func test_verify_rejects_dot_dot_entry_before_extracting() throws {
        let zip = dir.appendingPathComponent("evil-full.zip")
        try Fixture.zipWithEntry(named: "Demo/../../escape.txt", to: zip)
        let w = try work()
        XCTAssertThrowsUpdaterError(try PackageVerifier.verify(zip: zip, in: w, expecting: Fixture.expectations(sha: try Fixture.sha(zip)))) {
            if case .unsafeArchive = $0 { return true } else { return false }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: w.appendingPathComponent("extracted").path), "nothing may be extracted")
    }

    func test_dots_inside_names_are_allowed() throws {
        let zip = dir.appendingPathComponent("ok.zip")
        try Fixture.zipWithEntry(named: "Demo/Demo..app/Contents/a..b", to: zip)
        XCTAssertNoThrow(try PackageVerifier.checkEntryNames(of: zip))
    }

    func test_symlink_inside_app_pointing_outside_rejected() throws {
        let zip = try releaseZip { app in
            try FileManager.default.createSymbolicLink(atPath: app.appendingPathComponent("Contents/Resources").path,
                                                       withDestinationPath: "/etc")
        }
        XCTAssertThrowsUpdaterError(try PackageVerifier.verify(zip: zip, in: try work(), expecting: Fixture.expectations(sha: try Fixture.sha(zip)))) {
            if case .unsafeArchive = $0 { return true } else { return false }
        }
    }

    private func nonSymlinkedWorkDirectory() throws -> URL {
        let fm = FileManager.default
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let buildDir = packageRoot.appendingPathComponent(".build", isDirectory: true)

        var candidates: [URL] = []
        if let caches = try? fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true) {
            candidates.append(caches)
        }
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath: buildDir.path, isDirectory: &isDirectory), isDirectory.boolValue {
            candidates.append(buildDir)
        }
        candidates.append(packageRoot)

        for parent in candidates {
            let candidate = parent.resolvingSymlinksInPath()
                .appendingPathComponent("GRU-dangling-\(UUID().uuidString)", isDirectory: true)
            do {
                try fm.createDirectory(at: candidate, withIntermediateDirectories: false)
            } catch {
                continue
            }
            let physicalPath: String?
            if let rawPath = realpath(candidate.path, nil) {
                defer { free(rawPath) }
                physicalPath = String(cString: rawPath)
            } else {
                physicalPath = nil
            }
            if candidate.resolvingSymlinksInPath().path == candidate.path && physicalPath == candidate.path {
                return candidate
            }
            try? fm.removeItem(at: candidate)
        }
        throw XCTSkip("No writable directory without ancestor symlinks available (tried Caches and package checkout)")
    }

    /// Extracts outside `/var` and `/tmp`, which are themselves symlinks to `/private/...`: that is where
    /// apps live (`/Applications`), and there a filesystem-based symlink check silently accepts dangling links.
    func test_dangling_symlinks_pointing_outside_rejected() throws {
        let realWork = try nonSymlinkedWorkDirectory()
        defer { try? FileManager.default.removeItem(at: realWork) }
        XCTAssertEqual(realWork.resolvingSymlinksInPath().path, realWork.path, "precondition: no symlink above the work folder")
        let targets = [("absolute_missing", "/Users/nonexistent/Library/LaunchAgents/evil.plist"),
                       ("relative_escape_missing", "../../../outside/evil"),
                       ("relative_escape_via_missing_dir", "missing/../../../../evil")]
        for (name, target) in targets {
            let zip = try releaseZip { app in
                try FileManager.default.createSymbolicLink(atPath: app.appendingPathComponent("Contents/link").path,
                                                           withDestinationPath: target)
                try Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
            }
            let work = realWork.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: false)
            XCTAssertThrowsUpdaterError(try PackageVerifier.verify(zip: zip, in: work, expecting: Fixture.expectations(sha: try Fixture.sha(zip))),
                                        "\(name): target=\(target)") {
                if case .unsafeArchive = $0 { return true } else { return false }
            }
            try FileManager.default.removeItem(at: dir.appendingPathComponent("staging"))
        }
    }

    func test_symlink_staying_inside_app_allowed() throws {
        let zip = try releaseZip { app in
            let res = app.appendingPathComponent("Contents/Resources", isDirectory: true)
            try FileManager.default.createDirectory(at: res, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: res.appendingPathComponent("real.txt"))
            try FileManager.default.createSymbolicLink(atPath: res.appendingPathComponent("alias.txt").path, withDestinationPath: "real.txt")
            try Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path])
        }
        XCTAssertNoThrow(try PackageVerifier.verify(zip: zip, in: try work(), expecting: Fixture.expectations(sha: try Fixture.sha(zip))))
    }

    func test_app_that_is_a_symlink_rejected() throws {
        let root = dir.appendingPathComponent("tree", isDirectory: true)
        let elsewhere = dir.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let real = try Fixture.makeApp(in: elsewhere)
        let link = root.appendingPathComponent("Demo.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        XCTAssertThrowsUpdaterError(try PackageVerifier.checkAppTree(link, in: root)) {
            if case .unsafeArchive = $0 { return true } else { return false }
        }
    }

    func test_executable_symlink_rejected() throws {
        let app = try Fixture.makeApp(in: dir, sign: false)
        let exe = app.appendingPathComponent("Contents/MacOS/Demo")
        try FileManager.default.removeItem(at: exe)
        try FileManager.default.createSymbolicLink(atPath: exe.path, withDestinationPath: "/bin/sh")
        XCTAssertThrowsUpdaterError(try PackageVerifier.checkExecutable(exe, in: app)) {
            if case .unsafeArchive = $0 { return true } else { return false }
        }
    }

    func test_inside_check_needs_path_separator() {
        let root = URL(fileURLWithPath: "/tmp/work")
        XCTAssertTrue(PackageVerifier.isInside(URL(fileURLWithPath: "/tmp/work/A.app"), root))
        XCTAssertFalse(PackageVerifier.isInside(URL(fileURLWithPath: "/tmp/work2/A.app"), root), "sibling folder sharing a prefix")
        XCTAssertFalse(PackageVerifier.isInside(root, root), "the root itself is not inside")
    }

    func test_two_apps_rejected() throws {
        let staging = dir.appendingPathComponent("two/Demo", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try Fixture.makeApp(in: staging)
        try Fixture.makeApp(in: staging, name: "Other")
        let zip = dir.appendingPathComponent("two.zip")
        try Fixture.zip(staging, to: zip)
        XCTAssertThrowsUpdaterError(try PackageVerifier.verify(zip: zip, in: try work(), expecting: Fixture.expectations(sha: try Fixture.sha(zip)))) {
            if case .invalidPackage(let why) = $0 { return why.contains("2 apps") } else { return false }
        }
    }

    func test_archive_without_app_rejected() throws {
        let zip = dir.appendingPathComponent("none.zip")
        try Fixture.zipWithEntry(named: "Demo/readme.txt", to: zip)
        XCTAssertThrowsUpdaterError(try PackageVerifier.verify(zip: zip, in: try work(), expecting: Fixture.expectations(sha: try Fixture.sha(zip)))) {
            if case .invalidPackage(let why) = $0 { return why.contains("no .app") } else { return false }
        }
    }

    func test_bundle_version_must_match_tag() throws {
        let zip = try releaseZip(version: "1.0.9")
        XCTAssertThrowsUpdaterError(try PackageVerifier.verify(zip: zip, in: try work(), expecting: Fixture.expectations(sha: try Fixture.sha(zip)))) {
            $0 == .versionMismatch(tag: "v1.1.0", bundleVersion: "1.0.9")
        }
    }

    func test_prerelease_tag_matches_prerelease_bundle_version() throws {
        let zip = try releaseZip(version: "1.1.0-beta.3")
        let expected = Fixture.expectations(sha: try Fixture.sha(zip), version: "1.1.0-beta.3")
        XCTAssertNoThrow(try PackageVerifier.verify(zip: zip, in: try work(), expecting: expected))
    }

    func test_prerelease_tag_rejects_final_bundle_version() throws {
        let zip = try releaseZip(version: "1.1.0")
        let expected = Fixture.expectations(sha: try Fixture.sha(zip), version: "1.1.0-beta.3")
        XCTAssertThrowsUpdaterError(try PackageVerifier.verify(zip: zip, in: try work(), expecting: expected)) {
            $0 == .versionMismatch(tag: "v1.1.0-beta.3", bundleVersion: "1.1.0")
        }
    }

    func test_bundle_identifier_must_match() throws {
        let zip = try releaseZip(bundleID: "com.attacker.app")
        XCTAssertThrowsUpdaterError(try PackageVerifier.verify(zip: zip, in: try work(), expecting: Fixture.expectations(sha: try Fixture.sha(zip)))) {
            $0 == .bundleIdentifierMismatch(expected: "com.example.demo", actual: "com.attacker.app")
        }
    }

    func test_ad_hoc_update_fails_team_requirement() throws {
        let zip = try releaseZip()
        let requirement = PackageExpectations.requirement(teamIdentifier: "ABCDE12345")
        let expected = Fixture.expectations(sha: try Fixture.sha(zip), requirement: requirement)
        XCTAssertThrowsUpdaterError(try PackageVerifier.verify(zip: zip, in: try work(), expecting: expected)) {
            if case .signatureRequirementNotMet(let r, _) = $0 { return r == requirement } else { return false }
        }
    }

    func test_forged_team_identifier_fails_team_requirement() throws {
        let zip = try releaseZip(executable: .script) { app in
            try Fixture.forgeTeamIdentifier("ABCDE12345", in: app)
            XCTAssertEqual(try CodeSignature.teamIdentifier(of: app), "ABCDE12345", "precondition: the forged field is what a naive check reads")
            XCTAssertNoThrow(try CodeSignature.check(app, requirement: nil), "precondition: the forged ad-hoc signature is otherwise valid")
        }
        let requirement = PackageExpectations.requirement(teamIdentifier: "ABCDE12345")
        let expected = Fixture.expectations(sha: try Fixture.sha(zip), requirement: requirement)
        XCTAssertThrowsUpdaterError(try PackageVerifier.verify(zip: zip, in: try work(), expecting: expected)) {
            if case .signatureRequirementNotMet = $0 { return true } else { return false }
        }
    }

    func test_modified_after_signing_rejected() throws {
        let zip = try releaseZip { app in
            try Data("tampered".utf8).write(to: app.appendingPathComponent("Contents/MacOS/Demo"))
        }
        XCTAssertThrowsUpdaterError(try PackageVerifier.verify(zip: zip, in: try work(), expecting: Fixture.expectations(sha: try Fixture.sha(zip)))) {
            if case .invalidSignature = $0 { return true } else { return false }
        }
    }

    func test_unsigned_app_rejected() throws {
        let zip = try releaseZip { app in
            try FileManager.default.removeItem(at: app.appendingPathComponent("Contents/_CodeSignature"))
            try Shell.run("/usr/bin/codesign", ["--remove-signature", app.appendingPathComponent("Contents/MacOS/Demo").path])
        }
        XCTAssertThrowsUpdaterError(try PackageVerifier.verify(zip: zip, in: try work(), expecting: Fixture.expectations(sha: try Fixture.sha(zip)))) {
            if case .invalidSignature = $0 { return true } else { return false }
        }
    }

    func test_minimum_system_version_above_this_mac_rejected() throws {
        let zip = try releaseZip(minimumSystemVersion: "99.0")
        XCTAssertThrowsUpdaterError(try PackageVerifier.verify(zip: zip, in: try work(), expecting: Fixture.expectations(sha: try Fixture.sha(zip)))) {
            if case .incompatible(let why) = $0 { return why.contains("macOS 99.0") } else { return false }
        }
    }

    func test_minimum_system_version_below_this_mac_allowed() throws {
        let zip = try releaseZip(minimumSystemVersion: "11.0")
        XCTAssertNoThrow(try PackageVerifier.verify(zip: zip, in: try work(), expecting: Fixture.expectations(sha: try Fixture.sha(zip))))
    }

    func test_unparseable_minimum_system_version_rejected() throws {
        let zip = try releaseZip(minimumSystemVersion: "twelve")
        XCTAssertThrowsUpdaterError(try PackageVerifier.verify(zip: zip, in: try work(), expecting: Fixture.expectations(sha: try Fixture.sha(zip)))) {
            if case .invalidPackage(let why) = $0 { return why.contains("LSMinimumSystemVersion") } else { return false }
        }
    }

    func test_extracted_app_has_no_quarantine_attribute() throws {
        let zip = try releaseZip()
        try Shell.run("/usr/bin/xattr", ["-w", "com.apple.quarantine", "0081;00000000;Test;", zip.path])
        let app = try PackageVerifier.verify(zip: zip, in: try work(), expecting: Fixture.expectations(sha: try Fixture.sha(zip)))
        let attributes = try Shell.run("/usr/bin/xattr", ["-r", app.url.path])
        XCTAssertFalse(attributes.contains("com.apple.quarantine"), "quarantine copied from the zip: \(attributes)")
    }

    func test_architecture_compatibility() {
        let arm = NSBundleExecutableArchitectureARM64, intel = NSBundleExecutableArchitectureX86_64
        let cases: [(name: String, archs: [Int], current: Int, rosetta: Bool, want: Bool)] = [
            ("universal_on_arm", [arm, intel], arm, false, true),
            ("arm_only_on_arm", [arm], arm, false, true),
            ("intel_only_on_arm_with_rosetta", [intel], arm, true, true),
            ("intel_only_on_arm_without_rosetta", [intel], arm, false, false),
            ("arm_only_on_intel", [arm], intel, true, false),
            ("intel_only_on_intel", [intel], intel, false, true),
        ]
        for c in cases {
            let got = PackageVerifier.isCompatible(architectures: c.archs, current: c.current, rosettaInstalled: c.rosetta)
            XCTAssertEqual(got, c.want, "\(c.name): archs=\(c.archs) current=\(c.current) rosetta=\(c.rosetta)")
        }
    }
}
