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
    private let opensLinks: Bool
    @State private var shown: String
    @State private var shownAt = ContinuousClock.now

    /// Creates the view.
    ///
    /// - Parameters:
    ///   - text: The markdown.
    ///   - isStreaming: Whether the answer is still arriving.
    ///   - opensLinks: Whether a tapped link opens. `false` shows links as styled text that opens nothing, for text
    ///     the user is still writing.
    public init(_ text: String, isStreaming: Bool = false, opensLinks: Bool = true) {
        self.text = text
        self.isStreaming = isStreaming
        self.opensLinks = opensLinks
        _shown = State(initialValue: text)
    }

    /// Whether a tap on `url` opens it: when the text opens links and the address is one an answer may open.
    static func opens(_ url: URL, opensLinks: Bool) -> Bool {
        opensLinks && MarkdownPreparation.opens(url)
    }

    public var body: some View {
        Markdown(MarkdownPreparation.prepare(shown, isStreaming: isStreaming))
            .markdownTheme(.ibuddy)
            .markdownImageProvider(PlaceholderImageProvider())
            .markdownInlineImageProvider(PlaceholderInlineImageProvider())
            .textSelection(.enabled)
            // Rewriting covers inline links. This also stops autolinks and reference links to another app.
            .environment(
                \.openURL,
                OpenURLAction { Self.opens($0, opensLinks: opensLinks) ? .systemAction : .discarded }
            )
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
    /// `markdown`, with remote images replaced by links that show their alt text, links that aren't `http`,
    /// `https`, `mailto` or `tel` replaced by their text, and, while streaming, an open code block closed and a
    /// link that hasn't finished arriving hidden.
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
                lines.append(openFence == nil ? neutralizingLinks(in: neutralizingImages(in: line)) : line)
            }
        }
        if isStreaming, let openFence { lines.append(openFence) }
        if isStreaming, openFence == nil, let last = lines.popLast() { lines.append(hidingUnfinishedLink(in: last)) }
        return lines.joined(separator: "\n")
    }

    /// The schemes a link in an answer may open. `mailto` and `tel` stay, because the system confirms before
    /// sending or calling.
    static let openableSchemes: Set<String> = ["http", "https", "mailto", "tel"]

    /// Whether a tapped link in an answer may open: only when its scheme is openable.
    static func opens(_ url: URL) -> Bool {
        url.scheme.map { openableSchemes.contains($0.lowercased()) } ?? false
    }

    /// A line with each link whose scheme isn't openable reduced to its text.
    ///
    /// `[text](address)` becomes `text`, so a link in an answer can't launch another app. Images were already turned into links, so this sees every link.
    private static func neutralizingLinks(in line: String) -> String {
        guard line.contains("](") else { return line }
        return line.replacing(/\[(?<text>[^\[\]]*)\]\((?<url>[^)\s]*)(?:\s+"[^"]*")?\)/) { match in
            let address = String(match.output.url)
            guard let colon = address.firstIndex(of: ":"),
                !address[..<colon].contains("/"), !address[..<colon].contains("?"), !address[..<colon].contains("#")
            else { return String(match.output.0) }
            let scheme = address[..<colon].lowercased()
            return openableSchemes.contains(scheme) ? String(match.output.0) : String(match.output.text)
        }
    }

    /// The last line of a streaming answer, without a link that is still arriving.
    ///
    /// A citation, `([site](…`,
    /// is hidden until it is complete, and any other link shows only its text.
    static func hidingUnfinishedLink(in line: String) -> String {
        if let open = line.range(of: "([", options: .backwards), !line[open.lowerBound...].contains("))") {
            var kept = line[..<open.lowerBound]
            while kept.last == " " { kept = kept.dropLast() }
            return String(kept)
        }
        guard let bracket = line.lastIndex(of: "[") else { return line }
        let tail = line[bracket...]
        if let close = tail.range(of: "]("), !tail[close.upperBound...].contains(")") {
            return String(line[..<bracket]) + tail[tail.index(after: tail.startIndex)..<close.lowerBound]
        }
        if !tail.contains("]") { return String(line[..<bracket]) + tail.dropFirst() }
        return line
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
