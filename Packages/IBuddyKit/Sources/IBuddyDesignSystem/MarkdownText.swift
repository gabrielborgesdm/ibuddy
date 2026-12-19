internal import MarkdownUI
public import SwiftUI

/// An assistant answer rendered from markdown.
///
/// - Lists, headings, code blocks and tables are laid out as real views.
/// - While the answer streams in, it is parsed at most every 50 ms, and a code block that hasn't been closed
///   yet is shown as code.
/// - It never makes a network request. A remote image is shown as a placeholder with its alt text, and a
///   link opens only when the user taps it.
public struct MarkdownText: View {
    /// The shortest time between two parses of a streaming answer.
    static let throttle = Duration.milliseconds(50)

    private let text: String
    private let isStreaming: Bool
    @State private var shown: String
    @State private var shownAt = ContinuousClock.now

    /// Creates the view.
    ///
    /// - Parameters:
    ///   - text: The markdown.
    ///   - isStreaming: Whether the answer is still arriving.
    public init(_ text: String, isStreaming: Bool = false) {
        self.text = text
        self.isStreaming = isStreaming
        _shown = State(initialValue: text)
    }

    public var body: some View {
        Markdown(MarkdownPreparation.prepare(shown, isStreaming: isStreaming))
            .markdownTheme(.ibuddy)
            .markdownImageProvider(PlaceholderImageProvider())
            .markdownInlineImageProvider(PlaceholderInlineImageProvider())
            .textSelection(.enabled)
            .task(id: text) {
                let wait = Self.throttle - (ContinuousClock.now - shownAt)
                if wait > .zero { try? await Task.sleep(for: wait) }
                guard !Task.isCancelled else { return }
                shown = text
                shownAt = .now
            }
    }
}

/// Makes markdown safe and tidy to render.
enum MarkdownPreparation {
    /// `markdown`, with remote images replaced by links that show their alt text, and, while streaming, an
    /// open code block closed.
    static func prepare(_ markdown: String, isStreaming: Bool) -> String {
        var lines: [String] = []
        var openFence: String?
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if let fence = fenceMarker(of: line) {
                if openFence == nil {
                    openFence = fence
                } else if fence == openFence {
                    openFence = nil
                }
                lines.append(line)
            } else {
                lines.append(openFence == nil ? neutralizingImages(in: line) : line)
            }
        }
        if isStreaming, let openFence { lines.append(openFence) }
        return lines.joined(separator: "\n")
    }

    private static func fenceMarker(of line: String) -> String? {
        let trimmed = line.drop { $0 == " " }
        for marker in ["```", "~~~"] where trimmed.hasPrefix(marker) { return marker }
        return nil
    }

    /// `![alt](url)` becomes `[🖼 alt](url)`: text the user can tap, and nothing to fetch.
    private static func neutralizingImages(in line: String) -> String {
        guard line.contains("![") else { return line }
        return line.replacing(/!\[(?<alt>[^\]]*)\]\((?<url>[^)\s]*)(?:\s+"[^"]*")?\)/) { match in
            let alt = match.output.alt.trimmingCharacters(in: .whitespaces)
            let label = alt.isEmpty ? DSString.resolve("markdown.image.placeholder") : alt
            return "[\u{1F5BC}\u{FE0F} \(label)](\(match.output.url))"
        }
    }
}

/// Shows a placeholder where MarkdownUI would load a block image.
private struct PlaceholderImageProvider: ImageProvider {
    func makeImage(url: URL?) -> some View {
        Label(url?.host() ?? DSString.resolve("markdown.image.placeholder"), systemImage: "photo")
            .foregroundStyle(.secondary)
    }
}

/// Shows a symbol where MarkdownUI would load an inline image.
private struct PlaceholderInlineImageProvider: InlineImageProvider {
    func image(with _: URL, label _: String) async throws -> Image {
        Image(systemName: "photo")
    }
}
