public import SwiftUI

/// A dot that pulses to say IBuddy is working.
///
/// With Reduce Motion on it stays still. It is hidden from VoiceOver: the conversation announces what is
/// happening once instead.
struct PulsingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 10

    var body: some View {
        Circle()
            .fill(.primary)
            .frame(width: size, height: size)
            .phaseAnimator(Self.phases(reduceMotion: reduceMotion)) { content, opacity in
                content.opacity(opacity)
            } animation: { _ in
                Motion.standard.animation(reduceMotion: reduceMotion)
            }
            .accessibilityHidden(true)
    }

    /// The opacities the dot moves between: two to pulse, or one, so it stays still, with Reduce Motion.
    static func phases(reduceMotion: Bool) -> [Double] {
        reduceMotion ? [1.0] : [0.4, 1.0]
    }
}

/// Shows that IBuddy is thinking, before the first words of an answer arrive.
public struct ThinkingIndicator: View {
    /// Creates the indicator.
    public init() {}

    public var body: some View {
        PulsingDot()
            .frame(minHeight: AnswerLayoutMetrics.footerHeight, alignment: .leading)
            .accessibilityIdentifier("answer.thinking")
    }
}

/// The dot under an answer that is still streaming.
///
/// It sits in the slot the answer's action row takes when the answer finishes, so the text above doesn't move.
public struct StreamingMarker: View {
    /// Creates the marker.
    public init() {}

    public var body: some View {
        PulsingDot()
            .frame(minHeight: AnswerLayoutMetrics.footerHeight, alignment: .leading)
            .accessibilityIdentifier("answer.streaming")
    }
}

/// The one-line status of a tool that is running, such as "Checking Reminders…".
public struct ToolStatusLine: View {
    private let text: String

    /// Creates the line.
    ///
    /// - Parameter text: What IBuddy is doing, with no prefix.
    public init(_ text: String) { self.text = text }

    public var body: some View {
        HStack(alignment: .center, spacing: Spacing.s) {
            PulsingDot().fixedSize()
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: AnswerLayoutMetrics.footerHeight, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("answer.tool-status")
    }
}

/// A button that scrolls the conversation to its latest message.
public struct JumpToLatestButton: View {
    private let action: () -> Void

    /// Creates the button.
    public init(action: @escaping () -> Void) { self.action = action }

    public var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.down")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .ibSurface(in: Circle())
        .accessibilityLabel(DSString.resolve("jump.latest"))
        .accessibilityIdentifier("chat.jump-to-latest")
    }
}
