import Foundation

/// A version like `1.4.2`, `2.0` or `1.5.0-beta.2`, compared by Semantic Versioning 2.0 rules.
///
/// One to three numeric components are accepted; missing ones count as zero, so `1.4` equals `1.4.0`.
/// Build metadata after `+` is ignored.
public struct SemanticVersion: Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    public let prerelease: [String]

    public init(major: Int, minor: Int, patch: Int, prerelease: [String] = []) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.prerelease = prerelease
    }

    public init?(_ string: String) {
        let withoutBuild = string.split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)
        guard let main = withoutBuild.first else { return nil }
        if withoutBuild.count == 2, withoutBuild[1].isEmpty { return nil }

        let corePart: Substring
        var prerelease: [String] = []
        if let dash = main.firstIndex(of: "-") {
            corePart = main[..<dash]
            let identifiers = main[main.index(after: dash)...].split(separator: ".", omittingEmptySubsequences: false)
            guard !identifiers.isEmpty, identifiers.allSatisfy(Self.isValidPrereleaseIdentifier) else { return nil }
            prerelease = identifiers.map(String.init)
        } else {
            corePart = main
        }

        let parts = corePart.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count), parts.allSatisfy(Self.isValidNumber) else { return nil }
        var numbers = parts.compactMap { Int($0) }
        guard numbers.count == parts.count else { return nil }
        while numbers.count < 3 { numbers.append(0) }
        self.init(major: numbers[0], minor: numbers[1], patch: numbers[2], prerelease: prerelease)
    }

    public var isPrerelease: Bool { !prerelease.isEmpty }

    /// The same version without its prerelease part: `1.5.0-beta.2` → `1.5.0`.
    public var core: SemanticVersion { SemanticVersion(major: major, minor: minor, patch: patch) }

    public var description: String {
        let base = "\(major).\(minor).\(patch)"
        return prerelease.isEmpty ? base : base + "-" + prerelease.joined(separator: ".")
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        let l = [lhs.major, lhs.minor, lhs.patch], r = [rhs.major, rhs.minor, rhs.patch]
        if l != r { return l.lexicographicallyPrecedes(r) }
        switch (lhs.prerelease.isEmpty, rhs.prerelease.isEmpty) {
        case (true, true), (true, false): return false
        case (false, true): return true
        case (false, false): break
        }
        for (a, b) in zip(lhs.prerelease, rhs.prerelease) where a != b {
            switch (a.allSatisfy(\.isASCIIDigit) ? Int(a) : nil, b.allSatisfy(\.isASCIIDigit) ? Int(b) : nil) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a < b
            }
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }

    private static func isValidNumber(_ s: Substring) -> Bool {
        !s.isEmpty && s.allSatisfy(\.isASCIIDigit) && (s == "0" || s.first != "0") && s.count <= 9
    }

    private static func isValidPrereleaseIdentifier(_ s: Substring) -> Bool {
        guard !s.isEmpty, s.allSatisfy({ $0.isASCIIDigit || $0.isASCIILetter || $0 == "-" }) else { return false }
        if s.allSatisfy(\.isASCIIDigit) { return isValidNumber(s) }
        return true
    }
}

extension Character {
    var isASCIIDigit: Bool { ("0"..."9").contains(self) }
    var isASCIILetter: Bool { ("a"..."z").contains(self) || ("A"..."Z").contains(self) }
}
