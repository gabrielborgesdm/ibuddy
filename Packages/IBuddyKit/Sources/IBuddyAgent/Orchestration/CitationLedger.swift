internal import Foundation
internal import IBuddyCore
internal import IBuddyPluginSDK
internal import Synchronization

/// The notes and files a turn's tools pointed to, with the ids the answer cites them by.
///
/// A tool links to a document with `ibuddy-source://<key>` and says in its ``SourceCitation`` what the key
/// means. The ledger gives each document an opaque id for the turn, rewrites the keys in the tool's text to
/// those ids, and remembers what each id stands for. A link whose id the ledger didn't issue opens nothing, so
/// a model can't make a link to a document the turn never read.
final class CitationLedger: Sendable {
    /// The scheme of a link to a source.
    static let scheme = "ibuddy-source://"

    private struct State {
        var byDocument: [String: NoteCitation] = [:]
        var count = 0
    }

    /// What a call to ``issue(_:pluginID:in:)`` returns.
    struct Issued {
        /// The text with ids in place of keys.
        let text: String
        /// The citations that are new to the turn.
        let new: [NoteCitation]
        /// The id issued for each key.
        let ids: [String: String]
    }

    private let state = Mutex(State())

    /// Issues an id for each of `citations`, and rewrites the keys in `text` to those ids.
    ///
    /// - Parameters:
    ///   - citations: What the tool's keys stand for.
    ///   - pluginID: The plugin that ran the tool.
    ///   - text: What the tool returned.
    /// - Returns: The text with ids in place of keys, and the citations that are new to the turn.
    func issue(_ citations: [SourceCitation], pluginID: String, in text: String) -> Issued {
        guard !citations.isEmpty else { return Issued(text: text, new: [], ids: [:]) }
        var ids: [String: String] = [:]
        var new: [NoteCitation] = []
        state.withLock { state in
            for citation in citations where ids[citation.key] == nil {
                let identity = [
                    pluginID, citation.sourceID, citation.documentID, citation.section ?? "",
                    citation.page.map(String.init) ?? "",
                ].joined(separator: "\u{1F}")
                if let known = state.byDocument[identity] {
                    ids[citation.key] = known.id
                    continue
                }
                state.count += 1
                let issued = NoteCitation(
                    id: Self.makeID(state.count), kind: citation.kind == .file ? .file : .note, title: citation.title,
                    pluginID: pluginID, sourceID: citation.sourceID, documentID: citation.documentID,
                    section: citation.section, page: citation.page)
                state.byDocument[identity] = issued
                ids[citation.key] = issued.id
                new.append(issued)
            }
        }
        return Issued(text: Self.rewrite(text, ids: ids), new: new, ids: ids)
    }

    /// An id that is short and not a counter, so one is not guessed from another.
    private static func makeID(_ count: Int) -> String {
        let random = UInt32.random(in: 0..<UInt32.max)
        return "s\(count)" + String(random, radix: 36)
    }

    /// `value` with the keys rewritten in every string it holds.
    static func rewrite(_ value: JSONValue, ids: [String: String]) -> JSONValue {
        switch value {
        case .string(let text): .string(rewrite(text, ids: ids))
        case .array(let items): .array(items.map { rewrite($0, ids: ids) })
        case .object(let members): .object(members.mapValues { rewrite($0, ids: ids) })
        default: value
        }
    }

    /// `text` with `ibuddy-source://<key>` replaced by `ibuddy-source://<id>` for every key in `ids`.
    ///
    /// A key ends at the first character that isn't a letter, a digit, `-` or `_`.
    static func rewrite(_ text: String, ids: [String: String]) -> String {
        guard text.contains(scheme) else { return text }
        var result = ""
        var rest = Substring(text)
        while let range = rest.range(of: scheme) {
            result += rest[..<range.upperBound]
            rest = rest[range.upperBound...]
            let key = rest.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
            rest = rest.dropFirst(key.count)
            result += ids[String(key)] ?? String(key)
        }
        return result + rest
    }
}
