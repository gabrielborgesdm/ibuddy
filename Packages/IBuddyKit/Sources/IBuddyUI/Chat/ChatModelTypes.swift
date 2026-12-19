internal import Foundation
internal import IBuddyDesignSystem

/// Puts an answer on the clipboard as markdown and as plain text.
public protocol ClipboardWriting: Sendable {
    /// Writes `markdown`, and `plain` as its plain-text version.
    @MainActor func write(markdown: String, plain: String)
}

/// What the row under an answer needs, for the answer it sits under.
public struct AnswerContext: Equatable, Sendable {
    /// Whether this is the last answer of its turn, so the action row goes under it.
    public var isLastOfTurn: Bool
    /// The whole turn's answer text, for Copy and Share.
    public var turnText: String
    /// The model that wrote the turn's last answer, as the row says it.
    public var modelLabel: String
    /// Whether the turn has finished, so the row can show.
    public var turnEnded: Bool
    /// The web pages the turn cited, in the order first cited.
    var sources: [SourceItem] = []
}

/// What a running tool is doing, for the line that replaces the thinking indicator.
public enum ToolActivity: Equatable, Sendable {
    /// A tool is running, with what to say about it.
    case running(String)
    /// A tool is waiting for the user to confirm.
    case confirming
}
