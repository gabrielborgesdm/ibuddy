public import SwiftUI

/// One message in the conversation.
public struct MessageBubble<Content: View>: View {
    /// Who wrote the message.
    public enum Author: Sendable, Hashable {
        /// The user.
        case user
        /// The assistant.
        case assistant

        var spokenName: String {
            switch self {
            case .user: DSString.resolve("message.author.you")
            case .assistant: DSString.resolve("message.author.assistant")
            }
        }
    }

    private let author: Author
    private let content: Content

    /// Creates a bubble around `content`.
    public init(author: Author, @ViewBuilder content: () -> Content) {
        self.author = author
        self.content = content()
    }

    public var body: some View {
        HStack(spacing: 0) {
            if author == .user { Spacer(minLength: Spacing.xl) }
            content
                .padding(.horizontal, Spacing.m)
                .padding(.vertical, Spacing.s)
                .foregroundStyle(author == .user ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .background(background, in: RoundedRectangle(cornerRadius: Radius.bubble))
            if author == .assistant { Spacer(minLength: Spacing.xl) }
        }
        .frame(maxWidth: .infinity, alignment: author == .user ? .trailing : .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(author.spokenName)
    }

    private var background: AnyShapeStyle {
        author == .user ? AnyShapeStyle(IBColor.brandTint) : AnyShapeStyle(Color.secondary.opacity(0.15))
    }
}

extension MessageBubble where Content == Text {
    /// A bubble with plain text.
    public init(author: Author, text: String) {
        self.init(author: author) { Text(text) }
    }
}
