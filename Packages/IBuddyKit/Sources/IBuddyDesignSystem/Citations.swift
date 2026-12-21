public import SwiftUI

/// One citation in an answer: a web page, or a note or file by its id.
public enum CitationLink: Hashable, Sendable {
    case web(URL)
    case source(id: String, title: String)
}

/// Finds the citations an answer writes inline: a web link in parentheses right after the cited text, such as
/// `([apple.com](https://www.apple.com/newsroom/…))`.
public enum Citations {
    /// `markdown` without its citations, and the cited addresses in order, each once.
    ///
    /// A link anywhere else, or one that isn't `http` or `https`, is left as it is.
    public static func extract(_ markdown: String) -> (text: String, urls: [URL]) {
        let found = extract(markdown, ledger: IBSourceLedger())
        return (found.text, found.links.compactMap { if case .web(let url) = $0 { url } else { nil } })
    }

    /// `markdown` without its citations, and the cited pages, notes and files in order, each once.
    ///
    /// A link `ibuddy-source://<id>` is a chip only when `ledger` holds the id, and then it shows the ledger's
    /// title, not the model's label. Any other link of that kind is shown as its label alone, so it never looks
    /// like something that opens.
    public static func extract(_ markdown: String, ledger: IBSourceLedger) -> (text: String, links: [CitationLink]) {
        var links: [CitationLink] = []
        var seen: Set<String> = []
        var text = ""
        var rest = Substring(markdown)
        while let match = rest.firstMatch(of: pattern) {
            let address = String(match.output.address)
            if let id = sourceID(in: address) {
                var before = rest[..<match.range.lowerBound]
                if let title = ledger.titles[id] {
                    while before.last == " " { before = before.dropLast() }
                    let link = CitationLink.source(id: id, title: title)
                    if !links.contains(link) { links.append(link) }
                    text += before
                } else {
                    text += before + match.output.label
                }
                rest = rest[match.range.upperBound...]
                continue
            }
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
            if seen.insert(url.absoluteString).inserted { links.append(.web(url)) }
        }
        text += rest
        return resolvingPaths(in: stripSourceLinks(text), ledger: ledger, links: links)
    }

    // MARK: Links by path

    // A regex's output is a tuple of its captures.
    // swiftlint:disable large_tuple
    /// `[label](address)` where the address is plain or in `<…>` (so it may hold spaces), with no scheme.
    private static var pathLinkPattern: Regex<(Substring, label: Substring, address: Substring)> {
        /\[(?<label>[^\[\]\n]+)\]\((?<address><[^>\n]+>|[^\s()<>]+)(?:\s+"[^"]*")?\)/
    }
    // swiftlint:enable large_tuple

    /// Whether `address` starts with a scheme, such as `https:`.
    private static func hasScheme(_ address: String) -> Bool {
        guard let colon = address.firstIndex(of: ":") else { return false }
        let scheme = address[..<colon]
        return !scheme.isEmpty && scheme.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }
    }

    /// Turns a link whose address is a path of a document the turn cited into that document's chip, and any other link
    /// to a path into its text, so nothing that looks like a link opens something it isn't.
    private static func resolvingPaths(
        in text: String, ledger: IBSourceLedger, links: [CitationLink]
    ) -> (text: String, links: [CitationLink]) {
        guard text.contains("](") else { return (text, links) }
        var links = links
        var result = ""
        var rest = Substring(text)
        while let match = rest.firstMatch(of: pathLinkPattern) {
            let address = String(match.output.address)
            let previous = rest[..<match.range.lowerBound].last
            guard previous != "!", !hasScheme(address.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))) else {
                result += rest[..<match.range.upperBound]
                rest = rest[match.range.upperBound...]
                continue
            }
            var before = rest[..<match.range.lowerBound]
            var after = rest[match.range.upperBound...]
            // A citation in parentheses takes its parentheses with it.
            if before.last == "(", after.first == ")" {
                before = before.dropLast()
                after = after.dropFirst()
            }
            if let id = ledger.id(forPath: address), let title = ledger.titles[id] {
                while before.last == " " { before = before.dropLast() }
                let link = CitationLink.source(id: id, title: title)
                if !links.contains(link) { links.append(link) }
                result += before
            } else {
                result += before + match.output.label
            }
            rest = after
        }
        return (result + rest, links)
    }

    /// The id in `address` when it is a link to a note or a file.
    ///
    /// Models sometimes put `https://` in front of the link they were given, so `https://ibuddy-source://id` is
    /// read as `ibuddy-source://id`: opened as a web address, it would send the user to the browser.
    private static func sourceID(in address: String) -> String? {
        let prefix = "\(SourceItem.sourceScheme)://"
        var rest = Substring(address)
        for web in ["https://", "http://"] where rest.lowercased().hasPrefix(web + prefix) {
            rest = rest.dropFirst(web.count)
        }
        guard rest.lowercased().hasPrefix(prefix) else { return nil }
        let id = rest.dropFirst(prefix.count)
        return id.isEmpty ? nil : String(id)
    }

    /// `text` with each `[label](ibuddy-source://…)` shown as its label.
    private static func stripSourceLinks(_ text: String) -> String {
        guard text.localizedCaseInsensitiveContains("\(SourceItem.sourceScheme)://") else { return text }
        return text.replacing(sourceLinkPattern) { String($0.output.label) }
    }

    private static var sourceLinkPattern: Regex<(Substring, label: Substring)> {
        /\[(?<label>[^\[\]\n]+)\]\((?i:https?:\/\/)?(?i:ibuddy-source):\/\/[^\s()]*\)/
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
