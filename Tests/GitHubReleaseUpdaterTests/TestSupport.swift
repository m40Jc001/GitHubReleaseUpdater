import Foundation
import XCTest
@testable import GitHubReleaseUpdater

enum Fixture {
    static func tempDirectory(_ name: String = #function) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("GRU-\(name.filter(\.isLetter))-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url.resolvingSymlinksInPath()
    }

    enum Executable {
        /// A real Mach-O binary for this Mac, so architecture checks see a normal app.
        case machO
        /// A shell script: its signature lives in `_CodeSignature/CodeDirectory`, which `forgeTeamIdentifier` edits.
        case script
    }

    /// A minimal runnable bundle, ad-hoc signed.
    @discardableResult
    static func makeApp(in directory: URL, name: String = "Demo", bundleID: String = "com.example.demo",
                        version: String = "1.1.0", executable: Executable = .machO,
                        minimumSystemVersion: String? = nil, sign: Bool = true) throws -> URL {
        let app = directory.appendingPathComponent("\(name).app", isDirectory: true)
        let macOS = app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOS, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleExecutable": name,
            "CFBundleName": name,
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": version,
            "CFBundleVersion": version,
        ].merging(minimumSystemVersion.map { ["LSMinimumSystemVersion": $0] } ?? [:]) { $1 }
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: app.appendingPathComponent("Contents/Info.plist"))
        let exe = macOS.appendingPathComponent(name)
        switch executable {
        case .machO:
            try FileManager.default.copyItem(at: try machOBinary(), to: exe)
        case .script:
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: exe)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        if sign { try Shell.run("/usr/bin/codesign", ["--force", "--sign", "-", app.path]) }
        return app
    }

    private static let machOLock = NSLock()
    private static var cachedMachO: URL?

    static func machOBinary() throws -> URL {
        try machOLock.locked {
            if let cachedMachO { return cachedMachO }
            let dir = try tempDirectory("machO")
            let source = dir.appendingPathComponent("main.c")
            try Data("int main(void) { return 0; }\n".utf8).write(to: source)
            let binary = dir.appendingPathComponent("main")
            try Shell.run("/usr/bin/cc", ["-o", binary.path, source.path])
            cachedMachO = binary
            return binary
        }
    }

    /// Writes `team` into the Team ID field of an ad-hoc signature, as an attacker can: ad-hoc
    /// signatures have no certificate, so nothing vouches for that field. Needs a `.script` app.
    static func forgeTeamIdentifier(_ team: String, in app: URL) throws {
        let script = """
        import os, struct, sys
        team = sys.argv[2].encode() + b'\\0'
        for name in ('CodeDirectory', 'CodeRequirements-1'):
            path = os.path.join(sys.argv[1], 'Contents/_CodeSignature', name)
            # codesign may emit only one CodeDirectory (no alternate slot).
            if name == 'CodeRequirements-1' and not os.path.exists(path):
                continue
            d = bytearray(open(path, 'rb').read())
            magic, length, version = struct.unpack('>III', d[0:12])
            assert magic == 0xfade0c02 and version == 0x20100, hex(version)
            hash_off, ident_off = struct.unpack('>II', d[0x10:0x18])
            new = d[:0x30] + b'\\0\\0\\0\\0' + d[0x30:]
            struct.pack_into('>I', new, 4, length + 4 + len(team))
            struct.pack_into('>I', new, 8, 0x20200)
            struct.pack_into('>II', new, 0x10, hash_off + 4, ident_off + 4)
            struct.pack_into('>I', new, 0x30, length + 4)
            open(path, 'wb').write(bytes(new + team))
        """
        try Shell.run("/usr/bin/python3", ["-I", "-c", script, app.path, team])
    }

    /// Zips `item` the way release scripts do: `ditto -c -k --keepParent`.
    static func zip(_ item: URL, to zip: URL) throws {
        try Shell.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", item.path, zip.path])
    }

    /// A zip whose single entry has exactly `entryName`, for paths `ditto` refuses to create.
    static func zipWithEntry(named entryName: String, to zip: URL) throws {
        let script = "import sys, zipfile\nwith zipfile.ZipFile(sys.argv[1], 'w') as z: z.writestr(sys.argv[2], 'x')"
        try Shell.run("/usr/bin/python3", ["-c", script, zip.path, entryName])
    }

    static func sha(_ file: URL) throws -> String { try PackageVerifier.sha256Hex(of: file) }

    static func expectations(sha: String, version: String = "1.1.0", bundleID: String? = "com.example.demo",
                             requirement: String? = nil) -> PackageExpectations {
        PackageExpectations(sha256: sha, version: SemanticVersion(version)!, tag: "v\(version)",
                            bundleIdentifier: bundleID, codeRequirement: requirement)
    }
}

/// Serves canned responses to URLSession. A route can answer with data or redirect elsewhere, and the
/// redirect goes through URLSession's real redirect handling, so the downloader's delegate sees it.
final class MockURLProtocol: URLProtocol {
    enum Route {
        case data(status: Int, body: Data, headers: [String: String] = [:])
        case redirect(to: URL)
    }

    private static let lock = NSLock()
    private static var routes: [String: Route] = [:]
    private(set) static var requested: [URL] = []

    static func set(_ routes: [String: Route]) {
        lock.locked { self.routes = routes; requested = [] }
    }

    static var configuration: URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return config
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let route = Self.lock.locked { () -> Route? in
            Self.requested.append(url)
            return Self.routes[url.absoluteString]
        }
        switch route {
        case .redirect(let target)?:
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: ["Location": target.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
        case .data(let status, let body, let headers)?:
            var fields = headers
            fields["Content-Length"] = String(body.count)
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let half = body.count / 2
            client?.urlProtocol(self, didLoad: body.prefix(half))
            client?.urlProtocol(self, didLoad: body.dropFirst(half))
            client?.urlProtocolDidFinishLoading(self)
        case nil:
            let response = HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}

func XCTAssertThrowsUpdaterError<T>(_ expression: @autoclosure () throws -> T, _ message: String = "",
                                     file: StaticString = #filePath, line: UInt = #line,
                                     _ check: (UpdaterError) -> Bool) {
    do {
        let value = try expression()
        XCTFail("expected an error, got \(value). \(message)", file: file, line: line)
    } catch let error as UpdaterError {
        XCTAssertTrue(check(error), "unexpected error: \(error). \(message)", file: file, line: line)
    } catch {
        XCTFail("unexpected non-updater error: \(error). \(message)", file: file, line: line)
    }
}

func assertThrowsUpdaterError(_ body: () async throws -> Void, _ message: String = "",
                              file: StaticString = #filePath, line: UInt = #line,
                              _ check: (UpdaterError) -> Bool) async {
    do {
        try await body()
        XCTFail("expected an error. \(message)", file: file, line: line)
    } catch let error as UpdaterError {
        XCTAssertTrue(check(error), "unexpected error: \(error). \(message)", file: file, line: line)
    } catch {
        XCTFail("unexpected non-updater error: \(error). \(message)", file: file, line: line)
    }
}
