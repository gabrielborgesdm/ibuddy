internal import Foundation
public import IBuddyPluginSDK

extension String {
    /// Line endings as `\n` and Unicode in NFC, so the same text is the same however a file spells it.
    ///
    /// Real files mix CRLF into notes and write file names in NFD, which breaks structure and links.
    public var normalizedForIndex: String {
        replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .precomposedStringWithCanonicalMapping
    }
}

extension SourceDocument {
    /// The document with every id, title and block normalized with `String.normalizedForIndex`.
    public func normalized() -> SourceDocument {
        var copy = self
        copy.id = id.precomposedStringWithCanonicalMapping
        copy.title = title.normalizedForIndex
        copy.metadata = metadata.mapValues(\.normalizedForIndex)
        copy.blocks = blocks.map { block in
            var block = block
            block.text = block.text.normalizedForIndex
            return block
        }
        return copy
    }
}
