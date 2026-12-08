import CryptoKit
import Foundation

/// The app found inside a downloaded zip after every check passed.
package struct VerifiedApp: Sendable, Equatable {
    package let url: URL
    package let bundleIdentifier: String
    package let shortVersion: String
    package let teamIdentifier: String?
}

/// What the app inside the archive must match.
package struct PackageExpectations: Sendable {
    package var sha256: String
    package var version: SemanticVersion
    package var tag: String
    /// nil skips the check (only `updater-doctor` does that, when no bundle id is given).
    package var bundleIdentifier: String?
    /// A code-signing requirement the update must satisfy, e.g. the installed app's designated requirement.
    /// nil when the installed app is ad-hoc signed: then any valid signature is accepted.
    package var codeRequirement: String?

    package init(sha256: String, version: SemanticVersion, tag: String, bundleIdentifier: String?, codeRequirement: String?) {
        self.sha256 = sha256
        self.version = version
        self.tag = tag
        self.bundleIdentifier = bundleIdentifier
        self.codeRequirement = codeRequirement
    }

    /// A requirement that only accepts apps signed with an Apple-issued certificate of this Team ID.
    package static func requirement(teamIdentifier: String) -> String {
        CodeSignature.teamRequirement(teamIdentifier)
    }
}

package enum PackageVerifier {
    /// Checks `zip`, extracts it into `workDirectory` and returns the single `.app` inside.
    ///
    /// Order: sha256 → entry names → extract → locate one `.app` → symlinks and paths →
    /// version, bundle id → executable → code signature and requirement → runs on this Mac.
    package static func verify(zip: URL, in workDirectory: URL, expecting expected: PackageExpectations) throws -> VerifiedApp {
        let actual = try sha256Hex(of: zip)
        guard actual == expected.sha256.lowercased() else {
            throw UpdaterError.checksumMismatch(expected: expected.sha256, actual: actual)
        }
        try checkEntryNames(of: zip)
        let extracted = workDirectory.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extracted, withIntermediateDirectories: true)
        try Shell.run("/usr/bin/ditto", ["-x", "-k", "--noqtn", zip.path, extracted.path])
        let app = try locateApp(in: extracted)
        try checkAppTree(app, in: extracted)

        guard let bundle = Bundle(url: app), let info = bundle.infoDictionary else {
            throw UpdaterError.invalidPackage("\(app.lastPathComponent) has no readable Info.plist")
        }
        guard let shortVersion = info["CFBundleShortVersionString"] as? String else {
            throw UpdaterError.invalidPackage("\(app.lastPathComponent) has no CFBundleShortVersionString")
        }
        guard let bundleVersion = SemanticVersion(shortVersion), bundleVersion == expected.version else {
            throw UpdaterError.versionMismatch(tag: expected.tag, bundleVersion: shortVersion)
        }
        guard let bundleID = bundle.bundleIdentifier else {
            throw UpdaterError.invalidPackage("\(app.lastPathComponent) has no bundle identifier")
        }
        if let wanted = expected.bundleIdentifier, wanted != bundleID {
            throw UpdaterError.bundleIdentifierMismatch(expected: wanted, actual: bundleID)
        }
        guard let executable = bundle.executableURL else {
            throw UpdaterError.invalidPackage("\(app.lastPathComponent) has no CFBundleExecutable")
        }
        try checkExecutable(executable, in: app)

        try CodeSignature.check(app, requirement: expected.codeRequirement)
        let team = try CodeSignature.teamIdentifier(of: app)
        try checkRunsOnThisMac(bundle)
        return VerifiedApp(url: app, bundleIdentifier: bundleID, shortVersion: shortVersion, teamIdentifier: team)
    }

    package static func sha256Hex(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Rejects absolute paths and `..` components before anything is extracted.
    static func checkEntryNames(of zip: URL) throws {
        let names = try Shell.run("/usr/bin/zipinfo", ["-1", zip.path]).split(separator: "\n")
        for name in names where name.hasPrefix("/") || name.split(separator: "/").contains("..") {
            throw UpdaterError.unsafeArchive("entry \"\(name)\" points outside the archive")
        }
    }

    /// Exactly one `.app`, either at the top level or inside one top-level folder.
    static func locateApp(in directory: URL) throws -> URL {
        let fm = FileManager.default
        var found: [URL] = []
        for item in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) where item.lastPathComponent != "__MACOSX" {
            if item.pathExtension == "app" {
                found.append(item)
            } else if try isDirectory(item) {
                found += try fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil).filter { $0.pathExtension == "app" }
            }
        }
        guard found.count == 1, let app = found.first else {
            throw UpdaterError.invalidPackage(found.isEmpty
                ? "no .app found in the archive"
                : "the archive contains \(found.count) apps: \(found.map(\.lastPathComponent).joined(separator: ", "))")
        }
        return app
    }

    /// The app must not be a symlink, must resolve inside `root`, and no symlink inside it may point outside the app.
    static func checkAppTree(_ app: URL, in root: URL) throws {
        guard try !isSymlink(app) else { throw UpdaterError.unsafeArchive("\(app.lastPathComponent) is a symbolic link") }
        guard isInside(app, root) else { throw UpdaterError.unsafeArchive("\(app.lastPathComponent) resolves outside the extraction folder") }
        var walkError: Error?
        guard let items = FileManager.default.enumerator(at: app, includingPropertiesForKeys: [.isSymbolicLinkKey], options: [],
                                                         errorHandler: { _, error in walkError = error; return false }) else {
            throw UpdaterError.invalidPackage("cannot list the contents of \(app.lastPathComponent)")
        }
        for case let item as URL in items {
            if try isSymlink(item), !linkStaysInside(item, app) {
                throw UpdaterError.unsafeArchive("\(item.path.dropFirst(app.path.count)) links outside the app")
            }
        }
        if let walkError {
            throw UpdaterError.invalidPackage("cannot list the contents of \(app.lastPathComponent): \(walkError.localizedDescription)")
        }
    }

    static func checkExecutable(_ executable: URL, in app: URL) throws {
        guard try !isSymlink(executable) else { throw UpdaterError.unsafeArchive("the executable is a symbolic link") }
        guard isInside(executable, app) else { throw UpdaterError.unsafeArchive("the executable resolves outside the app") }
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw UpdaterError.invalidPackage("\(executable.lastPathComponent) is missing or not executable")
        }
    }

    /// Refuses an update that would not launch here, because the old app is gone once it is replaced.
    static func checkRunsOnThisMac(_ bundle: Bundle) throws {
        if let minimum = bundle.object(forInfoDictionaryKey: "LSMinimumSystemVersion") as? String {
            guard let required = SemanticVersion(minimum) else {
                throw UpdaterError.invalidPackage("LSMinimumSystemVersion \"\(minimum)\" is not a version")
            }
            let os = ProcessInfo.processInfo.operatingSystemVersion
            let current = SemanticVersion(major: os.majorVersion, minor: os.minorVersion, patch: os.patchVersion)
            guard !(current < required) else { throw UpdaterError.incompatible("it requires macOS \(minimum), this Mac runs \(current)") }
        }
        guard let architectures = bundle.executableArchitectures?.map(\.intValue), !architectures.isEmpty else {
            throw UpdaterError.invalidPackage("the executable is not a Mach-O binary")
        }
        guard isCompatible(architectures: architectures, current: currentArchitecture, rosettaInstalled: rosettaInstalled) else {
            throw UpdaterError.incompatible("its executable has no slice for this CPU")
        }
    }

    static func isCompatible(architectures: [Int], current: Int, rosettaInstalled: Bool) -> Bool {
        if architectures.contains(current) { return true }
        return current == NSBundleExecutableArchitectureARM64 && rosettaInstalled
            && architectures.contains(NSBundleExecutableArchitectureX86_64)
    }

    static var currentArchitecture: Int {
        #if arch(arm64)
        return NSBundleExecutableArchitectureARM64
        #else
        return NSBundleExecutableArchitectureX86_64
        #endif
    }

    static var rosettaInstalled: Bool {
        FileManager.default.fileExists(atPath: "/Library/Apple/usr/libexec/oah/libRosettaRuntime")
    }

    /// Follows the link text without touching the target, so links to paths that do not exist yet are judged too.
    static func linkStaysInside(_ link: URL, _ root: URL) -> Bool {
        guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { return false }
        let base = link.deletingLastPathComponent().resolvingSymlinksInPath()
        let target = destination.hasPrefix("/") ? URL(fileURLWithPath: destination) : base.appendingPathComponent(destination)
        return target.standardizedFileURL.path.hasPrefix(root.resolvingSymlinksInPath().path + "/")
    }

    static func isInside(_ url: URL, _ root: URL) -> Bool {
        url.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/")
    }

    static func isSymlink(_ url: URL) throws -> Bool {
        guard let value = try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink else {
            throw UpdaterError.invalidPackage("cannot read file attributes of \(url.lastPathComponent)")
        }
        return value
    }

    private static func isDirectory(_ url: URL) throws -> Bool {
        try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true && !isSymlink(url)
    }
}
