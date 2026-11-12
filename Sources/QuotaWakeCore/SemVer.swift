import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct SemVer: Comparable, Equatable, Sendable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int

    public var description: String {
        "\(major).\(minor).\(patch)"
    }

    public init(_ value: String) throws {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let major = Int(parts[0]),
              let minor = Int(parts[1]),
              let patch = Int(parts[2]),
              major >= 0,
              minor >= 0,
              patch >= 0,
              "\(major)" == parts[0],
              "\(minor)" == parts[1],
              "\(patch)" == parts[2] else {
            throw VersionError.invalidVersion(value)
        }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public static func tag(_ value: String) throws -> SemVer {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.first == "v" || trimmed.first == "V" {
            return try SemVer(String(trimmed.dropFirst()))
        }
        return try SemVer(trimmed)
    }

    public static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}

public enum VersionError: Error { case invalidVersion(String) }
