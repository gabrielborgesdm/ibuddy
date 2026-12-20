public import IBuddyCore
public import os

/// Writes log messages to `os.Logger`, marked private so they're redacted outside a debugger.
public struct SystemLogSink: LogSink {
    private let logger: Logger

    /// Creates a sink that logs under `category`.
    public init(subsystem: String = "dev.ibuddy", category: String) {
        self.logger = Logger(subsystem: subsystem, category: category)
    }

    public func log(_ level: LogLevel, _ message: String) {
        switch level {
        case .debug: logger.debug("\(message, privacy: .private)")
        case .info: logger.info("\(message, privacy: .private)")
        case .error: logger.error("\(message, privacy: .private)")
        }
    }

    public func logPublic(_ level: LogLevel, _ message: String) {
        switch level {
        case .debug: logger.debug("\(message, privacy: .public)")
        case .info: logger.info("\(message, privacy: .public)")
        case .error: logger.error("\(message, privacy: .public)")
        }
    }
}
