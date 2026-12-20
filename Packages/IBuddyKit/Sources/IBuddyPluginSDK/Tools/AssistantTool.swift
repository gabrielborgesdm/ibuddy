public import Foundation
public import IBuddyCore

/// What a tool does to the world.
///
/// Anything but `.read` needs the user's confirmation.
public enum ToolEffect: String, Sendable, Hashable, Codable, CaseIterable {
    /// Only reads data.
    case read
    /// Changes data on the device or in the user's own accounts.
    case write
    /// Sends something to another person or service.
    case externalSend
    /// Deletes or overwrites data.
    case destructive
}

/// Whether a tool's output may contain text an attacker controls.
public enum OutputTrust: Sendable, Hashable, Codable {
    /// Produced by IBuddy or the user.
    case trusted
    /// May contain text written by someone else (web pages, emails, notes).
    case untrusted

    /// The stricter of two trust levels: untrusted wins.
    public func combined(with other: Self) -> Self {
        self == .untrusted || other == .untrusted ? .untrusted : .trusted
    }
}

/// Where a turn was started.
public enum Surface: String, Sendable, Hashable, Codable {
    /// The chat or Quick Ask screen.
    case app
    /// Siri, Shortcuts, Spotlight or the Action Button.
    case quickAction
}

/// What a tool knows about the turn it runs in.
public struct ToolContext: Sendable, Hashable {
    /// The current date and time.
    public let date: Date
    /// The user's time zone.
    public let timeZone: TimeZone
    /// The user's locale.
    public let locale: Locale
    /// Where the turn started.
    public let surface: Surface
    /// The conversation the turn belongs to.
    public let conversationID: UUID

    /// Creates a tool context.
    public init(
        date: Date = Date(),
        timeZone: TimeZone = .current,
        locale: Locale = .current,
        surface: Surface = .app,
        conversationID: UUID = UUID()
    ) {
        self.date = date
        self.timeZone = timeZone
        self.locale = locale
        self.surface = surface
        self.conversationID = conversationID
    }
}

/// A tool the model can call.
public protocol AssistantTool: Sendable {
    /// The name the model calls it by, unique within the plugin.
    ///
    /// `reply` and every name that starts with `open_` are reserved for the assistant's own calls. A tool with
    /// one of them is left out, and the app logs an error naming the plugin and the tool.
    var name: String { get }
    /// What the tool does, for the model.
    var description: String { get }
    /// The arguments the tool accepts.
    var parameters: JSONSchema { get }
    /// What the tool does to the world.
    var effect: ToolEffect { get }
    /// Whether its output may contain attacker-controlled text.
    var trust: OutputTrust { get }
    /// What the chat says while the tool runs, such as "Checking Reminders…".
    ///
    /// `nil` makes the chat say "Using" and the plugin's name. Write a short phrase in the user's language.
    var progressTitle: String? { get }

    /// A plain-language description of the action for the confirmation, such as
    /// "Add the reminder 'Buy milk' for tomorrow at 9:00". `nil` uses a generic summary.
    func confirmationSummary(for arguments: JSONValue, context: ToolContext) -> String?

    /// Runs the tool.
    ///
    /// Arguments are validated against ``parameters`` before this is called. Throw to report a failure to
    /// the model, or return ``ToolOutput/error(_:actions:)``.
    func run(_ arguments: JSONValue, _ context: ToolContext) async throws -> ToolOutput
}

extension AssistantTool {
    /// No custom progress text.
    public var progressTitle: String? { nil }

    /// No custom summary.
    public func confirmationSummary(for _: JSONValue, context _: ToolContext) -> String? { nil }
}
