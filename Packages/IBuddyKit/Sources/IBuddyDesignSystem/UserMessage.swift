public import SwiftUI

/// A message the user sent: its attachments above, then its text in a bubble on the trailing side.
///
/// VoiceOver reads the author, then each attachment's kind and name, then the text. A message with no text has
/// no bubble. Its long-press menu copies the text, or opens it in a sheet to select part of it.
public struct UserMessage: View {
    private let text: String
    private let attachments: [AttachmentItem]
    private let onOpen: (UUID) -> Void
    private let onCopy: (() -> Void)?
    private let onSelectText: (() -> Void)?

    /// Creates the message.
    ///
    /// - Parameters:
    ///   - text: What the user typed. May be empty.
    ///   - attachments: What came with it.
    ///   - onOpen: Opens a preview of an attachment.
    ///   - onCopy: Puts the text on the clipboard, for the long-press menu.
    ///   - onSelectText: Opens the text in a sheet where part of it can be selected, for the long-press menu.
    public init(
        text: String, attachments: [AttachmentItem] = [], onOpen: @escaping (UUID) -> Void = { _ in },
        onCopy: (() -> Void)? = nil, onSelectText: (() -> Void)? = nil
    ) {
        self.text = text
        self.attachments = attachments
        self.onOpen = onOpen
        self.onCopy = onCopy
        self.onSelectText = onSelectText
    }

    public var body: some View {
        VStack(alignment: .trailing, spacing: Spacing.xs) {
            if !attachments.isEmpty { SentAttachments(items: attachments, onOpen: onOpen) }
            if !text.isEmpty {
                HStack(spacing: 0) {
                    Spacer(minLength: Spacing.xl)
                    Text(text)
                        .padding(.horizontal, Spacing.m)
                        .padding(.vertical, Spacing.s)
                        .foregroundStyle(.white)
                        .background(IBColor.brandTint, in: RoundedRectangle(cornerRadius: Radius.bubble))
                        .textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .contextMenu {
            if !text.isEmpty {
                if let onCopy {
                    Button(DSString.resolve("copy.copy"), systemImage: "doc.on.doc", action: onCopy)
                }
                if let onSelectText { SelectTextButton(action: onSelectText) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(DSString.resolve("message.author.you"))
    }
}
