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
    /// The summary of the confirmation that authorized this call, or `nil`.
    ///
    /// It is the exact ``ToolConfirmation/summary`` that was shown to the user (or that would have been shown for
    /// an always-allowed call). A tool whose confirmation is built from live data rebuilds it in ``AssistantTool/run(_:_:)``
    /// and acts only when the two are identical, so what runs is what was approved. Only a call that was authorized
    /// carries one: it is never present on a later call in the same turn, or on a resumed turn.
    public let approvedSummary: String?
    /// The files the user sent in this conversation, newest first.
    ///
    /// They describe the files only: a tool never gets a path or the bytes. A service the app gives the plugin reads
    /// a file by its id, and only from this conversation.
    public let conversationFiles: [ConversationFile]
    /// What the user changed in the confirmation's form before approving, or `nil`.
    ///
    /// Only the user writes it: it never comes from the model's arguments. A tool applies it over the arguments, both
    /// when it builds the confirmation again and when it runs.
    public let userEdits: ConfirmationEdits?
    /// Reads the bytes of the files in ``conversationFiles``, or `nil`.
    ///
    /// Only the context ``approving(_:files:)`` produces has one: a call the user approved, in its own conversation,
    /// for the files it was shown. A read-only tool, and a tool building its confirmation, have none.
    public let fileReader: ApprovedConversationFiles?

    /// Creates a tool context.
    public init(
        date: Date = Date(),
        timeZone: TimeZone = .current,
        locale: Locale = .current,
        surface: Surface = .app,
        conversationID: UUID = UUID(),
        approvedSummary: String? = nil,
        conversationFiles: [ConversationFile] = [],
        userEdits: ConfirmationEdits? = nil
    ) {
        self.init(
            date: date, timeZone: timeZone, locale: locale, surface: surface, conversationID: conversationID,
            approvedSummary: approvedSummary, conversationFiles: conversationFiles, userEdits: userEdits,
            fileReader: nil)
    }

    private init(
        date: Date, timeZone: TimeZone, locale: Locale, surface: Surface, conversationID: UUID,
        approvedSummary: String?, conversationFiles: [ConversationFile], userEdits: ConfirmationEdits?,
        fileReader: ApprovedConversationFiles?
    ) {
        self.userEdits = userEdits
        self.date = date
        self.timeZone = timeZone
        self.locale = locale
        self.surface = surface
        self.conversationID = conversationID
        self.approvedSummary = approvedSummary
        self.conversationFiles = conversationFiles
        self.fileReader = fileReader
    }

    /// A copy that carries `summary` as the approved one, and, when `files` is given, a reader for exactly this
    /// context's conversation and the files it lists.
    public func approving(_ summary: String?, files: (any ConversationFileReading)? = nil) -> Self {
        Self(
            date: date, timeZone: timeZone, locale: locale, surface: surface, conversationID: conversationID,
            approvedSummary: summary, conversationFiles: conversationFiles, userEdits: userEdits,
            fileReader: files.map {
                ApprovedConversationFiles(
                    reader: $0, conversation: conversationID, ids: Set(conversationFiles.map(\.id)))
            })
    }

    /// A copy without the conversation's files, for a tool that must not see them.
    public func withoutFiles() -> Self {
        Self(
            date: date, timeZone: timeZone, locale: locale, surface: surface, conversationID: conversationID,
            approvedSummary: approvedSummary, conversationFiles: [], userEdits: userEdits, fileReader: nil)
    }

    /// A copy that carries what the user changed in the confirmation.
    public func editing(_ edits: ConfirmationEdits?) -> Self {
        Self(
            date: date, timeZone: timeZone, locale: locale, surface: surface, conversationID: conversationID,
            approvedSummary: approvedSummary, conversationFiles: conversationFiles, userEdits: edits,
            fileReader: fileReader)
    }
}

/// A file the user sent in the conversation: what it is, never where it is.
public struct ConversationFile: Sendable, Hashable, Codable, Identifiable {
    /// The attachment's id.
    public let id: UUID
    /// The name shown in the conversation, such as "Photo 1".
    public let name: String
    /// The uniform type identifier, such as `public.jpeg`.
    public let typeIdentifier: String
    /// Its size in bytes.
    public let size: Int
    /// Whether the original carries the place it was taken.
    public let includesLocation: Bool
    /// Whether the original is kept.
    ///
    /// It isn't for a message sent before originals were kept: the prepared copy is all there is.
    public let isOriginal: Bool
    /// The type its stored original's first bytes show, such as `public.png`, when the platform could read them.
    ///
    /// The platform reads its own store to fill this in, so a confirmation can name a file as it will be written,
    /// before the plugin has any of its bytes. It can differ from ``typeIdentifier``: a chat names a photo "Photo 1"
    /// and records the type it was picked as.
    public let originalTypeIdentifier: String?

    /// Describes a file.
    public init(
        id: UUID, name: String, typeIdentifier: String, size: Int, includesLocation: Bool = false,
        isOriginal: Bool = true, originalTypeIdentifier: String? = nil
    ) {
        self.id = id
        self.name = name
        self.typeIdentifier = typeIdentifier
        self.size = size
        self.includesLocation = includesLocation
        self.isOriginal = isOriginal
        self.originalTypeIdentifier = originalTypeIdentifier
    }

    /// The short id the model names the file by, such as `a1b2c3d4`.
    public var shortID: String { String(id.uuidString.prefix(8)).lowercased() }
}

/// What a tool asks the user to approve, built before the user is asked.
public struct ToolConfirmation: Sendable, Hashable {
    /// One line: what Siri reads, and what ``AssistantTool/run(_:_:)`` must find unchanged.
    public var summary: String
    /// A heading such as "Send email".
    public var title: String?
    /// An SF Symbol name for the heading.
    public var symbol: String?
    /// What the approve button says.
    public var action: ConfirmationAction
    /// Labeled fields and a long text, shown instead of the plain summary.
    public var details: ConfirmationDetails?

    /// Creates a confirmation.
    public init(
        summary: String, title: String? = nil, symbol: String? = nil, action: ConfirmationAction = .allow,
        details: ConfirmationDetails? = nil
    ) {
        self.summary = summary
        self.title = title
        self.symbol = symbol
        self.action = action
        self.details = details
    }
}

/// Why a tool's confirmation could not be built.
public enum ToolConfirmationError: Error, Sendable, Hashable {
    /// The confirmation is too long for where the turn runs (Siri's dialog). The turn continues in the app, where
    /// the full confirmation is shown. Nothing is run and the model is given no result.
    case needsApp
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

    /// Whether the user may choose "Always allow" for the tool. `false` makes every call ask, and a grant stored
    /// for it is ignored.
    ///
    /// The default is `true`. It only matters for a tool that isn't read-only.
    var alwaysAllowable: Bool { get }

    /// Whether the tool uses the files the user sent in the conversation. The agent then tells the model each
    /// file's id, so it can name one. The default is `false`.
    var usesAttachments: Bool { get }

    /// Whether this call deletes something, so its confirmation is the red "Delete" one. The default is whether
    /// the tool's effect is ``ToolEffect/destructive``.
    func isDestructive(for arguments: JSONValue) -> Bool

    /// What the chat says while the tool runs with these arguments, such as "Reading Lisbon trip…".
    ///
    /// The default is ``progressTitle``.
    func progressTitle(for arguments: JSONValue) -> String?

    /// What the chat says while the tool runs with these arguments in this turn, such as "Saving IMG_1234.heic to
    /// your vault…". A tool sees the conversation's files in `context`.
    ///
    /// The default is ``progressTitle(for:)``.
    func progressTitle(for arguments: JSONValue, context: ToolContext) -> String?

    /// A plain-language description of the action for the confirmation, such as
    /// "Add the reminder 'Buy milk' for tomorrow at 9:00". `nil` uses a generic summary.
    func confirmationSummary(for arguments: JSONValue, context: ToolContext) -> String?

    /// What to ask the user to approve, built from live data before the user is asked.
    ///
    /// The default wraps ``confirmationSummary(for:context:)``. A tool whose confirmation depends on what is on a
    /// server or in a file (the real recipients of a reply, the lines a change touches) overrides this. Return `nil`
    /// when the tool can't describe the call: the call ends as an error without asking. Throwing, or taking longer
    /// than 15 seconds, does the same. Throw ``ToolConfirmationError/needsApp`` to continue the turn in the app.
    func confirmation(for arguments: JSONValue, context: ToolContext) async throws -> ToolConfirmation?

    /// Runs the tool.
    ///
    /// Arguments are validated against ``parameters`` before this is called. Throw to report a failure to
    /// the model, or return ``ToolOutput/error(_:actions:)``.
    func run(_ arguments: JSONValue, _ context: ToolContext) async throws -> ToolOutput
}

extension AssistantTool {
    /// The user may always allow it.
    public var alwaysAllowable: Bool { true }

    /// Doesn't read attachments.
    public var usesAttachments: Bool { false }

    /// Destructive when the tool's effect is.
    public func isDestructive(for _: JSONValue) -> Bool { effect == .destructive }

    /// No custom progress text.
    public var progressTitle: String? { nil }

    /// The same text whatever the arguments.
    public func progressTitle(for _: JSONValue) -> String? { progressTitle }

    /// Without the turn's context.
    public func progressTitle(for arguments: JSONValue, context _: ToolContext) -> String? {
        progressTitle(for: arguments)
    }

    /// No custom summary.
    public func confirmationSummary(for _: JSONValue, context _: ToolContext) -> String? { nil }

    /// A plain confirmation made from ``confirmationSummary(for:context:)``, or a generic one that names the call.
    public func confirmation(for arguments: JSONValue, context: ToolContext) async throws -> ToolConfirmation? {
        if let summary = confirmationSummary(for: arguments, context: context) {
            return ToolConfirmation(summary: summary)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = (try? encoder.encode(arguments)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "null"
        return ToolConfirmation(summary: "Run \(name) with \(json)")
    }
}
