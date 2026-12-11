/// A `major.minor.patch` version.
public struct SemanticVersion: Sendable, Hashable, Codable, Comparable, CustomStringConvertible {
    /// The major version.
    ///
    /// A change here breaks compatibility.
    public let major: Int
    /// The minor version.
    ///
    /// While the major version is 0, a change here may break compatibility.
    public let minor: Int
    /// The patch version.
    public let patch: Int

    /// Creates a version from its three parts.
    public init(_ major: Int, _ minor: Int, _ patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// Parses `major.minor.patch`.
    ///
    /// Returns `nil` for anything else.
    public init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, let major = Int(parts[0]), let minor = Int(parts[1]), let patch = Int(parts[2]),
            major >= 0, minor >= 0, patch >= 0
        else { return nil }
        self.init(major, minor, patch)
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    /// The SDK version this build of the app implements.
    public static let sdk = Self(0, 1, 0)

    /// Whether a plugin that targets `pluginSDK` can load in an app that implements `self`.
    ///
    /// The major versions must match. While the major version is 0, the minor versions must match too.
    public func accepts(pluginTargeting pluginSDK: Self) -> Bool {
        guard major == pluginSDK.major else { return false }
        return major != 0 || minor == pluginSDK.minor
    }
}
