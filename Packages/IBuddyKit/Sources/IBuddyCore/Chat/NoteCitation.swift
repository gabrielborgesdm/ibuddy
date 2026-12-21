internal import Foundation

/// A note or a file in a connected source that an answer cites.
///
/// The `id` is opaque and exists only for the turn that issued it: a link `ibuddy-source://<id>` in an answer
/// opens something only while the answer's saved sources hold that id.
public struct NoteCitation: Sendable, Hashable, Codable, Identifiable {
    /// What kind of source it is.
    public enum Kind: String, Sendable, Hashable, Codable {
        case note, file
    }

    /// The id the answer's link uses.
    public let id: String
    /// A note or a file.
    public let kind: Kind
    /// The title the chip and the Sources list show.
    public let title: String
    /// The plugin that owns the source.
    public let pluginID: String
    /// The source that holds the document.
    public let sourceID: String
    /// The document inside the source.
    public let documentID: String
    /// The section it points to, such as a heading.
    public let section: String?
    /// The page it points to.
    public let page: Int?

    /// Creates a citation.
    public init(
        id: String, kind: Kind, title: String, pluginID: String, sourceID: String, documentID: String,
        section: String? = nil, page: Int? = nil
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.pluginID = pluginID
        self.sourceID = sourceID
        self.documentID = documentID
        self.section = section
        self.page = page
    }

    /// The citations an answer links to, in their order: by its `ibuddy-source://` link or by the document's path.
    ///
    /// A turn's tools return more than the answer uses, and an answer that used none of them shows none.
    public static func linked(_ citations: [Self], in text: String) -> [Self] {
        guard !citations.isEmpty, !text.isEmpty else { return [] }
        let haystacks = SourcePath.searchable(text)
        return citations.filter { citation in
            let path = SourcePath.folded(citation.documentID)
            let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)?.lowercased() ?? path
            let link = "ibuddy-source://" + citation.id.lowercased()
            return haystacks.contains { $0.contains(link) || (!path.isEmpty && $0.contains(path)) }
                || haystacks.contains { !encoded.isEmpty && $0.contains(encoded) }
        }
    }

    /// The citations a turn keeps: those its answer links to, and those its cards open.
    ///
    /// A card (a note's blocks, a checklist) opens its note by an id the turn issued, in the card's own data. The
    /// turn's saved sources and the sources the chat holds after the turn both come from this, so a card's Open
    /// button works after the conversation is loaded again, and the two agree.
    ///
    /// - Parameters:
    ///   - citations: Everything the turn's tools pointed to, in the order first cited.
    ///   - text: The turn's answer.
    ///   - cardIDs: The ids the turn's cards carry, from ``ids(in:)``.
    /// - Returns: The citations the answer links to or a card opens, in the order they were first cited.
    public static func kept(_ citations: [Self], answer text: String, cardIDs: Set<String>) -> [Self] {
        let linked = Set(Self.linked(citations, in: text).map(\.id))
        return citations.filter { linked.contains($0.id) || cardIDs.contains($0.id) }
    }

    /// The ids of the form `ibuddy-source://<id>` that the strings inside `value` link to.
    public static func ids(in value: JSONValue) -> Set<String> {
        switch value {
        case .string(let text): ids(inText: text)
        case .array(let items): items.reduce(into: Set<String>()) { $0.formUnion(ids(in: $1)) }
        case .object(let members): members.values.reduce(into: Set<String>()) { $0.formUnion(ids(in: $1)) }
        default: []
        }
    }

    private static func ids(inText text: String) -> Set<String> {
        let scheme = "ibuddy-source://"
        var found: Set<String> = []
        var rest = Substring(text)
        while let range = rest.range(of: scheme) {
            rest = rest[range.upperBound...]
            let id = rest.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
            if !id.isEmpty { found.insert(String(id)) }
            rest = rest.dropFirst(id.count)
        }
        return found
    }

    /// Where in the document it points, as a short label: the section, or the page.
    public var locationLabel: String? {
        if let section, !section.isEmpty { return section }
        return page.map { "p. \($0)" }
    }
}
