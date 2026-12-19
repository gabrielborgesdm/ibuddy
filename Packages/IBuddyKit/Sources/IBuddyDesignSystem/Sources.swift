public import SwiftUI

/// A web page an answer cites, as the conversation shows it.
///
/// The site always comes from the address, never from the title: the title comes from the model or the page, so
/// it could name one site while the link goes to another.
public struct SourceItem: Identifiable, Hashable, Sendable {
    /// The page's address.
    public let url: URL
    /// What the row shows first: the page's title, or its site when the title is empty.
    public let title: String
    /// What the row shows second: the site, or the address's path when the title was empty.
    public let detail: String

    /// The page's address, which tells two sources apart.
    public var id: URL { url }

    /// Creates an item from a cited page.
    ///
    /// - Parameters:
    ///   - url: The page's address.
    ///   - title: The page's title, as reported. It may be empty.
    public init(url: URL, title: String) {
        self.url = url
        let host = SourceSite.name(of: url)
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            self.title = host
            let path = url.path()
            self.detail = path.isEmpty || path == "/" ? host : path
        } else {
            self.title = trimmed
            self.detail = host
        }
    }
}

/// The site an address belongs to, as people say it: `apple.com` for `https://www.apple.com/newsroom`.
public enum SourceSite {
    /// The address's host without `www.`, or the whole address when it has no host.
    public static func name(of url: URL) -> String {
        guard let host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else {
            return url.absoluteString
        }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// `address` as it is drawn: it may wrap between any two characters, but never gains a hyphen.
    ///
    /// A hyphen added at a line break would show a different site than the real one (`support.ap-ple.com`).
    /// A zero-width space after each character gives the text room to wrap without hyphenating. Use it only for
    /// what is drawn: VoiceOver reads the plain text through an explicit label.
    static func drawn(_ address: String) -> String {
        address.map(String.init).joined(separator: "\u{200B}")
    }
}

/// One cited page in the Sources list: its title, then its site.
///
/// Tapping it opens the page. Long-pressing offers Copy Link and Share. It loads nothing from the web: no icon,
/// no preview.
public struct SourceRow: View {
    private let item: SourceItem
    private let onOpen: () -> Void
    @Environment(\.ibCopyText) private var copyText

    /// Creates a row.
    ///
    /// - Parameters:
    ///   - item: The page.
    ///   - onOpen: Opens the page.
    public init(_ item: SourceItem, onOpen: @escaping () -> Void) {
        self.item = item
        self.onOpen = onOpen
    }

    /// Whether the page had no title, so the row shows its site as one.
    private var titleIsAddress: Bool { item.title == SourceSite.name(of: item.url) }

    public var body: some View {
        Button(action: onOpen) {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    // No line limits: the title and the site are always shown in full, at every text size.
                    Text(titleIsAddress ? SourceSite.drawn(item.title) : item.title)
                        .font(.body)
                        .foregroundStyle(.primary)
                    Text(SourceSite.drawn(item.detail))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(item.title), \(item.detail)"))
        // A link, not a button: VoiceOver reads "link", and the page opens outside IBuddy.
        .accessibilityRemoveTraits(.isButton)
        .accessibilityAddTraits(.isLink)
        .accessibilityHint(DSString.resolve("source.open.hint"))
        .contextMenu {
            Button(DSString.resolve("source.copyLink"), systemImage: "link") { copyText(item.url.absoluteString) }
            ShareLink(item: item.url)
        }
        .accessibilityIdentifier("source.row")
    }
}

/// A cited page inside an answer: a small capsule that names its site.
///
/// It opens the page with the environment's `openURL`, so in the default browser.
public struct CitationChip: View {
    private let url: URL
    @Environment(\.openURL) private var openURL
    @Environment(\.ibCopyText) private var copyText

    /// Creates a chip for the page at `url`.
    public init(url: URL) { self.url = url }

    /// What tapping the chip does: hands the cited address, unchanged, to `openURL`.
    static func open(_ url: URL, with openURL: OpenURLAction) {
        openURL(url)
    }

    public var body: some View {
        let site = SourceSite.name(of: url)
        Button {
            Self.open(url, with: openURL)
        } label: {
            // Primary text on the tinted capsule: the tint itself on its own fill is under 4.5:1.
            Text(SourceSite.drawn(site))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, Spacing.s)
                .padding(.vertical, Spacing.xs)
                .background(IBColor.brandTint.opacity(0.12), in: Capsule())
                // At least 44 points to tap, without making the capsule itself bigger.
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(format: DSString.resolve("citation.label %@"), site))
        .accessibilityHint(DSString.resolve("source.open.hint"))
        .accessibilityRemoveTraits(.isButton)
        .accessibilityAddTraits(.isLink)
        .accessibilityInputLabels([site])
        .contextMenu {
            Button(DSString.resolve("source.copyLink"), systemImage: "link") { copyText(url.absoluteString) }
            ShareLink(item: url)
        }
        .accessibilityIdentifier("citation.chip")
    }
}

/// Finds the citations an answer writes inline: a web link in parentheses right after the cited text, such as
/// `([apple.com](https://www.apple.com/newsroom/…))`.
public enum Citations {
    /// `markdown` without its citations, and the cited addresses in order, each once.
    ///
    /// A link anywhere else, or one that isn't `http` or `https`, is left as it is.
    public static func extract(_ markdown: String) -> (text: String, urls: [URL]) {
        var urls: [URL] = []
        var seen: Set<String> = []
        var text = ""
        var rest = Substring(markdown)
        while let match = rest.firstMatch(of: pattern) {
            let address = String(match.output.address)
            guard let url = URL(string: address), isWeb(url) else {
                text += rest[..<match.range.upperBound]
                rest = rest[match.range.upperBound...]
                continue
            }
            var before = rest[..<match.range.lowerBound]
            // The space that separated the citation from the cited text goes with it.
            while before.last == " " { before = before.dropLast() }
            text += before
            rest = rest[match.range.upperBound...]
            if seen.insert(url.absoluteString).inserted { urls.append(url) }
        }
        text += rest
        return (text, urls)
    }

    /// Whether `url` is an `http` or `https` address with a host.
    public static func isWeb(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return (scheme == "http" || scheme == "https") && url.host() != nil
    }

    // A regex's output is a tuple of its captures: the whole match, the label and the address.
    // swiftlint:disable large_tuple
    /// `([label](address))`, where the label has no brackets and the address no spaces or parentheses.
    private static var pattern: Regex<(Substring, label: Substring, address: Substring)> {
        /\(\[(?<label>[^\[\]\n]+)\]\((?<address>[^\s()]+)\)\)/
    }
    // swiftlint:enable large_tuple
}
