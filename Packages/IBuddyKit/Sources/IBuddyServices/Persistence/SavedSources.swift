internal import Foundation
internal import IBuddyCore

/// How an answer's cited pages are stored in `MessageRecord.sources`: a JSON array of web citations.
enum SavedSources {
    /// The data to store, or `nil` when the answer cited nothing.
    static func encode(_ sources: [WebCitation]) -> Data? {
        sources.isEmpty ? nil : try? JSONEncoder().encode(sources)
    }

    /// The saved sources, skipping any entry that doesn't decode as a web citation.
    static func decode(_ data: Data?) -> [WebCitation] {
        guard let data, let entries = try? JSONDecoder().decode([LossyCitation].self, from: data) else { return [] }
        return entries.compactMap(\.citation)
    }

    /// One saved source, or `nil` when it isn't an `http` or `https` citation.
    private struct LossyCitation: Decodable {
        let citation: WebCitation?

        init(from decoder: any Decoder) throws {
            citation = try? WebCitation(from: decoder)
        }
    }
}
