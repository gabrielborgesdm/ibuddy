public import SwiftUI

/// A web page, a note or a file an answer cites, as the conversation shows it.
///
/// The site of a web page always comes from the address, never from the title: the title comes from the model or
/// the page, so it could name one site while the link goes to another. A note or a file has no address of its
/// own: its `url` is `ibuddy-source://<id>`, and only the ids the turn issued open anything.
public struct SourceItem: Identifiable, Hashable, Sendable {
    /// What a source is.
    public enum Kind: String, Hashable, Sendable {
        case web, note, file
    }

    /// A web page, a note, or a file.
    public let kind: Kind
    /// The page's address, or `ibuddy-source://<id>` for a note or a file.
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
        self.kind = .web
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

extension SourceItem {
    /// The scheme of a link to a note or a file.
    public static let sourceScheme = "ibuddy-source"

    /// Creates an item for a note or a file of a connected source.
    ///
    /// - Parameters:
    ///   - id: The id the turn issued for it.
    ///   - kind: `.note` or `.file`.
    ///   - title: The document's title.
    ///   - location: The section or page it points to, if any.
    public init(sourceID id: String, kind: Kind, title: String, location: String?) {
        self.kind = kind
        self.url = URL(string: "\(Self.sourceScheme)://\(id)") ?? URL(fileURLWithPath: "/")
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title =
            trimmed.isEmpty ? DSString.resolve(kind == .file ? "source.kind.file" : "source.kind.note") : trimmed
        self.detail =
            location.flatMap { $0.isEmpty ? nil : $0 }
            ?? DSString.resolve(kind == .file ? "source.kind.file" : "source.kind.note")
    }

    /// The id of a note or a file, or `nil` for a web page.
    public var sourceID: String? { kind == .web ? nil : url.host(percentEncoded: false) }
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

    /// How a row presents itself, by what it holds: a page is a link that leaves IBuddy; a note or a file is a button
    /// that opens a preview.
    public struct Semantics: Equatable, Sendable {
        /// The symbol at the row's end.
        public let symbol: String
        /// Whether VoiceOver reads it as a link, which a note isn't: it is a button.
        public let isLink: Bool
        /// What VoiceOver reads.
        public let label: String
        /// What VoiceOver says a double tap does.
        public let hint: String
    }

    /// The semantics of a row for `item`.
    public static func semantics(of item: SourceItem) -> Semantics {
        Semantics(
            symbol: item.kind == .web ? "arrow.up.right" : "chevron.right", isLink: item.kind == .web,
            label: "\(item.title), \(item.detail)",
            hint: DSString.resolve(item.kind == .web ? "source.open.hint" : "source.note.hint"))
    }

    /// Whether the page had no title, so the row shows its site as one.
    private var titleIsAddress: Bool { item.kind == .web && item.title == SourceSite.name(of: item.url) }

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
                Image(systemName: Self.semantics(of: item).symbol)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.semantics(of: item).label))
        // A link, not a button: VoiceOver reads "link", and the page opens outside IBuddy.
        .accessibilityRemoveTraits(Self.semantics(of: item).isLink ? .isButton : [])
        .accessibilityAddTraits(Self.semantics(of: item).isLink ? .isLink : [])
        .accessibilityHint(Self.semantics(of: item).hint)
        .contextMenu {
            // A note has no address to copy or share: its link means something only in this answer.
            if item.kind == .web {
                Button(DSString.resolve("source.copyLink"), systemImage: "link") { copyText(item.url.absoluteString) }
                ShareLink(item: item.url)
            }
        }
        .accessibilityIdentifier(item.kind == .web ? "source.row" : "source.note.row")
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

/// What an answer's links to notes and files mean, for the answer being shown: id to title.
///
/// Only an id in the ledger becomes a chip. The agent issues the ids for a turn, so a link a model made up,
/// or one copied from a note's own text, opens nothing.
public struct IBSourceLedger: Sendable, Equatable {
    /// The titles by id.
    public var titles: [String: String]
    /// The ids by the path of the document in its source, as the ledger's ``normalize`` writes it.
    ///
    /// A model that doesn't write the link it was given may cite a note by its path, such as `Pessoal/Senhas.md`.
    public var paths: [String: String]
    /// The ids that name a file, such as a PDF, rather than a note.
    ///
    /// A chip for one reads "File: …".
    public var fileIDs: Set<String>
    /// How a path is written before it is looked up.
    ///
    /// The design system can't import `IBuddyCore`, so the screen that builds the ledger passes `SourcePath.normalized`:
    /// one helper for the ledger and for the citations an answer is saved with.
    public let normalize: @Sendable (String) -> String

    /// Creates a ledger.
    ///
    /// - Parameters:
    ///   - titles: The title of each id.
    ///   - paths: The id of each document path.
    ///   - fileIDs: The ids that name a file rather than a note.
    ///   - normalize: How a path is written before it is looked up. It must be the function that wrote the keys of
    ///     `paths`.
    public init(
        titles: [String: String] = [:], paths: [String: String] = [:], fileIDs: Set<String> = [],
        normalize: @escaping @Sendable (String) -> String = { $0 }
    ) {
        self.titles = titles
        self.paths = paths
        self.fileIDs = fileIDs
        self.normalize = normalize
    }

    /// Two ledgers are equal when they hold the same titles and paths.
    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.titles == rhs.titles && lhs.paths == rhs.paths && lhs.fileIDs == rhs.fileIDs
    }

    /// The id the ledger holds for a document at `path`.
    ///
    /// The exact path (as ``normalize`` writes it) is tried first. A model may change the case of a path it cites, so
    /// when there is no exact match, a match that ignores case counts only if exactly one path matches. Case is kept
    /// in the keys because a vault on a case-sensitive volume can hold `A.md` and `a.md`.
    public func id(forPath path: String) -> String? {
        let key = normalize(path)
        if let id = paths[key] { return id }
        let lowered = key.lowercased()
        let matches = paths.filter { $0.key.lowercased() == lowered }
        return matches.count == 1 ? matches.first?.value : nil
    }
}

/// Opens a note or a file by the id of the turn's ledger.
public struct IBOpenSourceAction: Sendable, Equatable {
    private let action: @Sendable (String) -> Void

    /// Creates the action.
    public init(_ action: @escaping @Sendable (String) -> Void) { self.action = action }

    /// Opens the source with `id`.
    public func callAsFunction(_ id: String) { action(id) }

    /// Always equal, for the same reason as ``IBCopyTextAction``.
    public static func == (_: Self, _: Self) -> Bool { true }
}

extension EnvironmentValues {
    /// The notes and files the answer being shown may cite.
    @Entry public var ibSourceLedger = IBSourceLedger()
    /// Opens a note or a file the answer cites.
    @Entry public var ibOpenSource = IBOpenSourceAction { _ in }
}

/// A cited note or file inside an answer: a small capsule with its title.
public struct NoteCitationChip: View {
    /// What the chip stands for.
    public enum Kind: Sendable, Hashable {
        case note, file

        var symbol: String { self == .note ? "doc.text" : "doc" }
    }

    private let id: String
    private let title: String
    private let kind: Kind
    @Environment(\.ibOpenSource) private var open

    /// Creates a chip for the note or file `id`, shown as `title`.
    public init(id: String, title: String, kind: Kind = .note) {
        self.id = id
        self.title = title
        self.kind = kind
    }

    /// What VoiceOver reads: "Note: Lisbon trip" or "File: Report.pdf".
    public static func accessibilityLabel(for kind: Kind, title: String) -> String {
        String(format: DSString.resolve(kind == .note ? "citation.note.label %@" : "citation.file.label %@"), title)
    }

    public var body: some View {
        Button {
            open(id)
        } label: {
            Label(title, systemImage: kind.symbol)
                .labelStyle(.titleAndIcon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, Spacing.s)
                .padding(.vertical, Spacing.xs)
                .background(IBColor.brandTint.opacity(0.12), in: Capsule())
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.accessibilityLabel(for: kind, title: title))
        .accessibilityHint(DSString.resolve("source.note.hint"))
        .accessibilityInputLabels([title])
        .accessibilityIdentifier("citation.note.chip")
    }
}
