/// How serious a log message is.
public enum LogLevel: Sendable, Hashable {
    case debug, info, error
}

/// Where components send diagnostic messages.
///
/// Messages must never contain secrets or user content. The app's sink writes them to `os.Logger` marked
/// private, and tests capture them to prove nothing sensitive leaked.
public protocol LogSink: Sendable {
    /// Records `message`.
    func log(_ level: LogLevel, _ message: String)

    /// Records `message`, which holds nothing the user wrote, so it may be readable outside a debugger.
    ///
    /// The default records it as ``log(_:_:)`` does.
    func logPublic(_ level: LogLevel, _ message: String)
}

extension LogSink {
    public func logPublic(_ level: LogLevel, _ message: String) { log(level, message) }
}

/// A sink that drops everything.
public struct DiscardingLogSink: LogSink {
    /// Creates the sink.
    public init() {}

    public func log(_: LogLevel, _: String) {}
}
