public import IBuddyCore

/// One input to the policy of a turn: where it came from and what it claims.
public struct PolicyInput: Sendable, Hashable {
    /// Identifies the source: a plugin id, a tool id or a message.
    public let source: String
    /// How far the content can be trusted.
    public let trust: OutputTrust
    /// Whether the content may go to cloud models.
    public let cloudAllowed: Bool

    /// Creates an input.
    public init(source: String, trust: OutputTrust, cloudAllowed: Bool) {
        self.source = source
        self.trust = trust
        self.cloudAllowed = cloudAllowed
    }
}

/// The strictest trust and data policy over everything that went into a result or a turn.
public struct EffectivePolicy: Sendable, Hashable {
    /// `untrusted` as soon as any input is.
    public var trust: OutputTrust
    /// `false` as soon as any input is restricted.
    public var cloudAllowed: Bool
    /// The first source that restricted the content, when `cloudAllowed` is `false`.
    public var restrictedBy: String?

    /// Creates a policy.
    public init(trust: OutputTrust, cloudAllowed: Bool, restrictedBy: String? = nil) {
        self.trust = trust
        self.cloudAllowed = cloudAllowed
        self.restrictedBy = restrictedBy
    }

    /// The policy of nothing: trusted and unrestricted.
    ///
    /// Combining with it changes nothing.
    public static let initial = Self(trust: .trusted, cloudAllowed: true)

    /// Takes the strictest value of every input.
    public static func combine(_ inputs: [PolicyInput]) -> Self {
        inputs.reduce(into: initial) { policy, input in
            policy.trust = policy.trust.combined(with: input.trust)
            if !input.cloudAllowed {
                if policy.cloudAllowed { policy.restrictedBy = input.source }
                policy.cloudAllowed = false
            }
        }
    }

    /// This policy made at least as strict as `other`.
    public func combining(_ other: Self) -> Self {
        var result = self
        result.trust = trust.combined(with: other.trust)
        if !other.cloudAllowed {
            if cloudAllowed { result.restrictedBy = other.restrictedBy }
            result.cloudAllowed = false
        }
        return result
    }
}

extension ToolOutput {
    /// The policy of this result: the tool's declared trust and the plugin's data policy, made stricter
    /// by whatever the result itself claims.
    ///
    /// A result can never loosen either.
    ///
    /// - Parameters:
    ///   - tool: The tool that produced the result.
    ///   - declaredTrust: The trust the tool declares for its output.
    ///   - pluginPolicy: The data policy of the tool's plugin.
    ///   - ownedSources: One input for every knowledge source the tool's plugin owns. A plugin's results
    ///     are as strict as the strictest of them, whether the tool read through the search service or straight from
    ///     files.
    /// - Returns: The policy the result gets.
    public func effectivePolicy(
        tool: ToolID, declaredTrust: OutputTrust, pluginPolicy: DataPolicy, ownedSources: [PolicyInput] = []
    ) -> EffectivePolicy {
        EffectivePolicy.combine(
            [
                PolicyInput(
                    source: tool.pluginID, trust: declaredTrust, cloudAllowed: pluginPolicy.cloudAllowed),
                PolicyInput(source: tool.rawValue, trust: trust ?? .trusted, cloudAllowed: cloudAllowed ?? true),
            ] + ownedSources)
    }
}
