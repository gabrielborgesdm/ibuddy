internal import Foundation

/// How a document's path in a connected source is written down, so how a model writes it doesn't decide whether it is found.
///
/// One helper serves the citations an answer links to (``NoteCitation/linked(_:in:)``), the chips a link becomes, and the
/// saved sources, so they can't disagree about the same path.
public enum SourcePath {
    /// The path without `<…>` around it, without escapes (`%20`) or a leading `./` or `/`, and in one Unicode form.
    ///
    /// Its case is kept: a vault on a case-sensitive volume can hold `A.md` and `a.md`.
    public static func normalized(_ path: String) -> String {
        var text = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("<"), text.hasSuffix(">") { text = String(text.dropFirst().dropLast()) }
        text = text.removingPercentEncoding ?? text
        while text.hasPrefix("./") { text = String(text.dropFirst(2)) }
        while text.hasPrefix("/") { text = String(text.dropFirst()) }
        return text.precomposedStringWithCanonicalMapping
    }

    /// ``normalized(_:)`` with its case folded, for a match that ignores case.
    public static func folded(_ path: String) -> String {
        normalized(path).lowercased()
    }

    /// An answer's text as it is searched for links: in one Unicode form, folded, with its escapes decoded.
    ///
    /// Both the text as written and the decoded text are returned, because a link may contain a `%` that is not an escape.
    public static func searchable(_ text: String) -> [String] {
        let written = text.precomposedStringWithCanonicalMapping.lowercased()
        guard let decoded = text.removingPercentEncoding else { return [written] }
        let decodedFolded = decoded.precomposedStringWithCanonicalMapping.lowercased()
        return decodedFolded == written ? [written] : [written, decodedFolded]
    }
}
