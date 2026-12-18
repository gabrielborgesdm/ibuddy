public import SwiftUI

/// An assistant answer that may still be arriving.
///
/// VoiceOver treats it as one element that updates, so it isn't interrupted for every word.
public struct StreamingText: View {
    private let text: String
    private let isStreaming: Bool

    /// Creates the view.
    ///
    /// - Parameters:
    ///   - text: The answer so far, as markdown.
    ///   - isStreaming: Whether more is coming.
    public init(_ text: String, isStreaming: Bool) {
        self.text = text
        self.isStreaming = isStreaming
    }

    public var body: some View {
        Group {
            if text.isEmpty && isStreaming {
                ProgressView().accessibilityLabel(DSString.resolve("streaming.thinking"))
            } else {
                MarkdownText(text, isStreaming: isStreaming)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isStreaming ? .updatesFrequently : [])
    }
}
