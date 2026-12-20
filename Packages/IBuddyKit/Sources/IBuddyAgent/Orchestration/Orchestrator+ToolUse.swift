internal import IBuddyCore

/// What the model must do first in a request.
extension Orchestrator {
    /// What the model must do first in this request.
    ///
    /// ``ToolUse/chooseFirst`` goes only to a provider that opens tool groups, and ``ToolUse/required(toolNames:)``
    /// only to one that declares forced calls. Both apply only until a tool call follows the user's message, so
    /// a resumed turn, or a request that carries a result, gets `.auto` (with the same groups).
    static func toolUse(
        _ selection: ToolSelection, messages: [ChatMessage], capabilities: ProviderCapabilities
    ) -> ToolUse {
        switch selection.toolUse {
        case .auto: return .auto
        case .chooseFirst:
            guard capabilities.supportsToolGroups, !selection.groups.isEmpty else { return .auto }
        case .required:
            guard capabilities.supportsForcedToolCalls else { return .auto }
        }
        let afterUser = messages.reversed().prefix { $0.role != .user }
        return afterUser.contains { !$0.toolCalls.isEmpty || $0.toolResult != nil } ? .auto : selection.toolUse
    }

    static func isRequired(_ toolUse: ToolUse) -> Bool {
        if case .required = toolUse { return true }
        return false
    }
}
