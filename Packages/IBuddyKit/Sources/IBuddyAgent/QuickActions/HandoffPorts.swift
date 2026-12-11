public import Foundation

/// A claim on extra background time from the system.
public struct BackgroundTaskToken: Sendable, Hashable {
    /// The system's identifier for the claim.
    public let rawValue: Int

    /// Creates a token.
    public init(rawValue: Int) { self.rawValue = rawValue }
}

/// Asks the system to keep the app running a little longer while a handed-off turn finishes.
public protocol BackgroundTaskProviding: Sendable {
    /// Starts a claim. `onExpiration` is called if the system takes the time back before ``end(_:)``.
    func begin(named name: String, onExpiration: @escaping @Sendable () -> Void) async -> BackgroundTaskToken
    /// Gives the time back.
    func end(_ token: BackgroundTaskToken) async
}

/// Local notifications about a handed-off turn.
public protocol HandoffNotifying: Sendable {
    /// Asks the user to allow notifications.
    func requestAuthorization() async
    /// Tells the user that the answer is ready. Tapping it opens `url`.
    ///
    /// The notification can't carry the answer. A notification can show on a locked screen, and the answer may
    /// come from the user's private data or from content other people wrote.
    func notifyCompleted(opening url: URL) async
    /// Tells the user that a tool is waiting for them. Tapping it opens `url`.
    ///
    /// For the same reason, it doesn't say what the tool is about to do.
    func notifyNeedsConfirmation(opening url: URL) async
}

/// Whether the user is looking at the app.
public protocol AppStateProviding: Sendable {
    /// Whether the app is in the foreground.
    func isAppActive() async -> Bool
}
