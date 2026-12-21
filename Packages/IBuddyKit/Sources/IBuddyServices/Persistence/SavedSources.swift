internal import Foundation
internal import IBuddyCore

/// How an answer's cited sources are stored in `MessageRecord.sources`: a JSON array.
///
/// A web citation is `{url, title}`, as it always was, so older builds still read it. A note or file of a
/// connected source has a `kind` and is skipped by a build that doesn't know it.
enum SavedSources {
    /// The data to store, or `nil` when the answer cited nothing.
    static func encode(_ sources: [WebCitation], notes: [NoteCitation] = []) -> Data? {
        guard !sources.isEmpty || !notes.isEmpty else { return nil }
        let entries = sources.map(Entry.web) + notes.map(Entry.note)
        return try? JSONEncoder().encode(entries)
    }

    /// The saved web sources, skipping any entry that doesn't decode as a web citation.
    static func decode(_ data: Data?) -> [WebCitation] { entries(data).compactMap(\.web) }

    /// The saved notes and files, skipping any entry that doesn't decode as one.
    static func decodeNotes(_ data: Data?) -> [NoteCitation] { entries(data).compactMap(\.note) }

    private static func entries(_ data: Data?) -> [Entry] {
        guard let data, let entries = try? JSONDecoder().decode([LossyEntry].self, from: data) else { return [] }
        return entries.compactMap(\.entry)
    }

    private enum Entry: Codable {
        case web(WebCitation)
        case note(NoteCitation)

        var web: WebCitation? { if case .web(let value) = self { value } else { nil } }
        var note: NoteCitation? { if case .note(let value) = self { value } else { nil } }

        private enum Probe: String, CodingKey { case kind }

        init(from decoder: any Decoder) throws {
            let kind = try decoder.container(keyedBy: Probe.self).decodeIfPresent(String.self, forKey: .kind)
            if kind == nil {
                self = .web(try WebCitation(from: decoder))
            } else {
                self = .note(try NoteCitation(from: decoder))
            }
        }

        func encode(to encoder: any Encoder) throws {
            switch self {
            case .web(let value): try value.encode(to: encoder)
            case .note(let value): try value.encode(to: encoder)
            }
        }
    }

    /// One saved source, or `nil` when it isn't one this build knows.
    private struct LossyEntry: Decodable {
        let entry: Entry?

        init(from decoder: any Decoder) throws {
            entry = try? Entry(from: decoder)
        }
    }
}
