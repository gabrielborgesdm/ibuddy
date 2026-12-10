internal import Foundation
public import Testing

/// Links a test to the OpenSpec scenario it verifies.
///
/// Every `#### Scenario:` in `openspec/specs/` (and in active changes) must have at least one test
/// tagged with its identifier. `scripts/check-spec-coverage.swift` enforces this in CI.
///
/// ```swift
/// @Test(.spec("confirmations/untrusted-content-forces-confirmation"))
/// func untrustedContentForcesConfirmation() async throws { … }
/// ```
///
/// The identifier is `<capability>/<scenario-slug>`. The capability is the spec folder name. The
/// slug is the scenario title lowercased, with each run of non-alphanumeric characters replaced
/// by `-`.
public struct SpecTrait: TestTrait, SuiteTrait {
    /// The `<capability>/<scenario-slug>` identifier.
    public let scenarioID: String

    /// Suites don't pass the tag on to their tests: each test names its own scenario.
    public var isRecursive: Bool { false }

    /// Whether `id` is shaped like `<capability>/<scenario-slug>` (lowercase kebab-case on both sides).
    public static func isValid(_ id: String) -> Bool {
        let parts = id.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        return parts.allSatisfy(isKebabCase)
    }

    /// Converts a scenario title into its slug, using the same rule as `check-spec-coverage.swift`.
    public static func slug(fromTitle title: String) -> String {
        var slug = ""
        var pendingDash = false
        for scalar in title.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII {
                if pendingDash && !slug.isEmpty { slug.append("-") }
                slug.unicodeScalars.append(scalar)
                pendingDash = false
            } else {
                pendingDash = true
            }
        }
        return slug
    }

    private static func isKebabCase(_ part: Substring) -> Bool {
        guard let first = part.first, let last = part.last, first != "-", last != "-" else { return false }
        return part.allSatisfy { ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "-" }
            && !part.contains("--")
    }
}

extension Trait where Self == SpecTrait {
    /// Tags this test with the OpenSpec scenario it verifies.
    ///
    /// See ``SpecTrait``.
    public static func spec(_ scenarioID: String) -> Self {
        SpecTrait(scenarioID: scenarioID)
    }
}
