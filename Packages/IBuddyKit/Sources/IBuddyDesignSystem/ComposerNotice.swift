public import SwiftUI

/// A short message above the field: what went wrong, what to do about it, and how to dismiss it.
///
/// It holds plain values. Dictation and attachments each make their own.
public struct ComposerNoticeContent: Equatable {
    /// How important a notice is, which decides which one shows when there are several.
    ///
    /// A dictation error that stopped listening comes first, then something that just happened, then a note about
    /// the draft as it stands, and last a dictation hint.
    public enum Priority: Int, Comparable, Sendable {
        case dictationError, event, state, dictationInformation

        public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// The text.
    public var message: String
    /// An SF Symbol.
    public var symbol: String
    /// The title of the button under the message, or `nil` for none.
    public var actionTitle: String?
    /// How important it is.
    public var priority: Priority
    /// Tells this notice from another with the same text.
    public var id: String

    /// Creates a notice.
    public init(
        message: String, symbol: String, actionTitle: String? = nil, priority: Priority, id: String? = nil
    ) {
        self.message = message
        self.symbol = symbol
        self.actionTitle = actionTitle
        self.priority = priority
        self.id = id ?? message
    }

    /// The most important of `notices`, the first among equals.
    public static func mostImportant(of notices: [Self?]) -> Self? {
        notices.compactMap { $0 }.enumerated().min {
            ($0.element.priority, $0.offset) < ($1.element.priority, $1.offset)
        }?
        .element
    }
}

/// A short message above the field: what went wrong, and what to do about it.
public struct ComposerNotice: View {
    private let content: ComposerNoticeContent
    private let onAction: () -> Void
    private let onDismiss: () -> Void

    /// Creates the notice.
    public init(_ content: ComposerNoticeContent, onAction: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        self.content = content
        self.onAction = onAction
        self.onDismiss = onDismiss
    }

    /// Creates the notice for a dictation problem.
    public init(
        _ notice: ComposerDictation.Notice, onAction: @escaping () -> Void, onDismiss: @escaping () -> Void
    ) {
        self.init(ComposerNoticeContent(notice), onAction: onAction, onDismiss: onDismiss)
    }

    public var body: some View {
        HStack(alignment: .top, spacing: Spacing.s) {
            Image(systemName: content.symbol)
                .foregroundStyle(.secondary)
                .padding(.top, Spacing.s)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(content.message)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Spacing.s)
                if let actionTitle = content.actionTitle {
                    Button(action: onAction) {
                        Text(actionTitle)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tint)
                            .multilineTextAlignment(.leading)
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    // A long model name wraps instead of being cut off, and the button grows to fit it.
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("composer.notice.action")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.footnote)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(DSString.resolve("composer.notice.dismiss"))
            .accessibilityIdentifier("composer.notice.dismiss")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("composer.notice")
        // Announced when it first appears, once, after any sheet or picker has finished going away.
        .task(id: content.id) {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            AccessibilityNotification.Announcement(content.message).post()
        }
    }
}

extension ComposerNoticeContent {
    /// The notice for a dictation problem.
    public init(_ notice: ComposerDictation.Notice) {
        switch notice {
        case .microphoneDenied:
            self.init(
                message: DSString.resolve("composer.notice.microphone"), symbol: "mic.slash",
                actionTitle: DSString.resolve("composer.notice.open-settings"), priority: .dictationError,
                id: "dictation.microphone")
        case .speechDenied:
            self.init(
                message: DSString.resolve("composer.notice.speech"), symbol: "mic.slash",
                actionTitle: DSString.resolve("composer.notice.open-settings"), priority: .dictationError,
                id: "dictation.speech")
        case .offline:
            self.init(
                message: DSString.resolve("composer.notice.offline"), symbol: "wifi.slash",
                priority: .dictationInformation, id: "dictation.offline")
        case .downloadFailed:
            self.init(
                message: DSString.resolve("composer.notice.download-failed"), symbol: "exclamationmark.triangle",
                actionTitle: DSString.resolve("composer.notice.try-again"), priority: .dictationError,
                id: "dictation.download")
        case .stopped:
            self.init(
                message: DSString.resolve("composer.notice.stopped"), symbol: "mic",
                priority: .dictationInformation, id: "dictation.stopped")
        case .failed:
            self.init(
                message: DSString.resolve("composer.notice.failed"), symbol: "exclamationmark.triangle",
                priority: .dictationError, id: "dictation.failed")
        }
    }
}
