public import IBuddyCore
public import IBuddyPluginSDK
public import IBuddyServices

/// Decides whether the user must be asked before a tool runs (design D8).
public enum ConfirmationPolicy {
    /// Whether to ask the user before running a tool.
    ///
    /// - Parameters:
    ///   - effect: What the tool does.
    ///   - alwaysAllowed: Whether the user chose "always allow" for this tool.
    ///   - turnTainted: Whether untrusted content has entered the turn.
    /// - Returns: `true` if the user must confirm.
    public static func mustConfirm(effect: ToolEffect, alwaysAllowed: Bool, turnTainted: Bool) -> Bool {
        switch effect {
        case .read: false
        case .write: !alwaysAllowed || turnTainted
        case .externalSend, .destructive: true
        }
    }

    /// Whether the confirmation for a tool with `effect` offers "always allow".
    public static func offersAlwaysAllow(for effect: ToolEffect) -> Bool {
        effect == .write
    }
}

/// Remembers which write tools the user chose to always allow.
public protocol AlwaysAllowStore: Sendable {
    /// Whether the user chose "always allow" for `tool`.
    func isAlwaysAllowed(_ tool: ToolID) -> Bool
    /// Remembers that the user chose "always allow" for `tool`.
    func allowAlways(_ tool: ToolID)
}

/// A store with nothing always-allowed.
///
/// Every side effect asks.
public struct NoAlwaysAllow: AlwaysAllowStore {
    /// Creates the store.
    public init() {}

    public func isAlwaysAllowed(_: ToolID) -> Bool { false }
    public func allowAlways(_: ToolID) {}
}

extension UserPreferences: AlwaysAllowStore {
    public func isAlwaysAllowed(_ tool: ToolID) -> Bool {
        alwaysAllowedTools.contains(tool)
    }

    public func allowAlways(_ tool: ToolID) {
        setAlwaysAllowed(true, for: tool)
    }
}
