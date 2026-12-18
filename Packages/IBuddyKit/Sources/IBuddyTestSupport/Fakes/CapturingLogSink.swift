public import IBuddyCore
internal import Synchronization

/// A log sink that keeps every message, so a test can look for things that must never be logged.
public final class CapturingLogSink: LogSink, Sendable {
    private let storage = Mutex<[String]>([])

    /// Creates an empty sink.
    public init() {}

    public func log(_: LogLevel, _ message: String) {
        storage.withLock { $0.append(message) }
    }

    /// Every message logged so far.
    public var messages: [String] { storage.withLock { $0 } }

    /// Whether any message contains `text`.
    public func contains(_ text: String) -> Bool {
        messages.contains { $0.contains(text) }
    }
}
