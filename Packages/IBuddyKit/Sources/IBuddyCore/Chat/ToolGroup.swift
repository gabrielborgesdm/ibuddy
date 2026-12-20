import Foundation

/// A set of tools the model can open, never a plugin.
///
/// A provider that declares ``ProviderCapabilities/supportsToolGroups`` keeps a group's tools closed until the
/// model asks for them with a call of its own (an opener), so a small model sees only the tools it needs. The
/// agent builds one group per enabled plugin, but the provider treats it as nothing more than a name, a
/// description and a list of tool names.
///
/// ``name`` and ``description`` come from a plugin's manifest. A provider shows them to the model as data about
/// the group, never as an instruction.
public struct ToolGroup: Sendable, Hashable {
    /// Identifies the group.
    ///
    /// It is opaque: a provider doesn't read meaning into it.
    public let id: String
    /// The name shown to the model, on one line.
    public let name: String
    /// What the group's tools do, on one line.
    public let description: String
    /// The ``ToolDefinition/name`` of every tool in the group.
    ///
    /// Each is one of the request's tools.
    public let toolNames: [String]

    /// Creates a group.
    public init(id: String, name: String, description: String, toolNames: [String]) {
        self.id = id
        self.name = name
        self.description = description
        self.toolNames = toolNames
    }

    /// Whether `name` can't be the name of a tool: the provider uses `reply` and every name that starts with
    /// `open_` for its own calls, which never reach the agent.
    public static func isReservedToolName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return lowered == replyName || lowered.hasPrefix(openerPrefix)
    }

    /// The name of the call that answers without opening a group.
    public static let replyName = "reply"
    /// What every opener's name starts with.
    public static let openerPrefix = "open_"
}
