internal import Foundation
internal import IBuddyCore
internal import IBuddyPluginSDK

/// Offers the tools of the plugins whose routing hints match the request (design D7).
///
/// A plugin matches when the request contains one of its keywords as a whole word or phrase, or shares
/// distinctive words with one of its example phrases. Plugins whose tools were used in the last few turns
/// stay offered, so a follow-up like "and add milk too" still reaches them. When more tools match than the
/// provider can take, the plugins with the strongest matches are kept.
///
/// Matching ignores case and accents. Core tools, which are always offered, would be added here; M0 has none.
public struct KeywordToolRouter: ToolRouter {
    private let stickyTurns: Int

    /// Points for a keyword found in the request.
    private static let keywordScore = 3
    /// Points for a distinctive word shared with an example phrase.
    private static let phraseWordScore = 1
    /// What a plugin used in a recent turn is worth when nothing in the request matches it.
    private static let stickyScore = 1
    /// Words shorter than this don't count when comparing with example phrases.
    private static let distinctiveLength = 4
    /// Common words that say nothing about which plugin is meant.
    private static let ordinaryWords: Set<String> = [
        "what", "with", "this", "that", "from", "have", "your", "please", "about", "into", "when", "where",
        "which", "will", "would", "could", "should", "there", "their", "them", "then", "than", "some", "much",
        "many", "just", "also", "like", "make", "need", "want",
    ]

    /// Creates a router.
    ///
    /// - Parameter stickyTurns: How many earlier turns keep a plugin offered after one of its tools was used.
    public init(stickyTurns: Int = 3) {
        self.stickyTurns = stickyTurns
    }

    public func select(from tools: [CatalogTool], for request: ToolRoutingRequest) -> [CatalogTool] {
        guard request.maxTools > 0 else { return [] }
        let words = Self.words(in: request.text)
        let sticky = recentlyUsedPlugins(in: request.history, among: tools)

        var order: [String] = []
        var byPlugin: [String: [CatalogTool]] = [:]
        for tool in tools {
            if byPlugin[tool.manifest.id] == nil { order.append(tool.manifest.id) }
            byPlugin[tool.manifest.id, default: []].append(tool)
        }

        let ranked: [(id: String, score: Int)] = order.compactMap { id in
            guard let manifest = byPlugin[id]?.first?.manifest else { return nil }
            var score = Self.score(manifest.routingHints, against: words)
            if sticky.contains(id) { score = max(score, Self.stickyScore) }
            return score > 0 ? (id, score) : nil
        }
        // A stable sort keeps registration order between equal scores.
        let strongestFirst = ranked.enumerated()
            .sorted { ($0.element.score, $1.offset) > ($1.element.score, $0.offset) }
            .map(\.element)

        var offered: [CatalogTool] = []
        for entry in strongestFirst {
            let room = request.maxTools - offered.count
            guard room > 0 else { break }
            offered.append(contentsOf: (byPlugin[entry.id] ?? []).prefix(room))
        }
        return offered
    }

    // MARK: Matching

    private static func score(_ hints: RoutingHints, against words: [String]) -> Int {
        let padded = " " + words.joined(separator: " ") + " "
        var score = 0
        for keyword in hints.keywords {
            let phrase = Self.words(in: keyword).joined(separator: " ")
            if !phrase.isEmpty, padded.contains(" \(phrase) ") { score += keywordScore }
        }
        let distinctive = Set(words.filter(isDistinctive))
        var shared: Set<String> = []
        for example in hints.examplePhrases {
            shared.formUnion(Set(Self.words(in: example).filter(isDistinctive)).intersection(distinctive))
        }
        return score + shared.count * phraseWordScore
    }

    private static func isDistinctive(_ word: String) -> Bool {
        word.count >= distinctiveLength && !ordinaryWords.contains(word)
    }

    /// Lowercase words with accents removed.
    private static func words(in text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }
            .map(String.init)
    }

    // MARK: Stickiness

    /// The plugins whose tools were called in the last `stickyTurns` turns of `history`.
    private func recentlyUsedPlugins(in history: [ChatMessage], among tools: [CatalogTool]) -> Set<String> {
        let starts = history.indices.filter { history[$0].role == .user }
        guard let first = starts.suffix(stickyTurns).first else { return [] }
        let owner = Dictionary(tools.map { ($0.modelName, $0.manifest.id) }, uniquingKeysWith: { first, _ in first })
        let names = history[first...].flatMap(\.toolCalls).map(\.name)
        return Set(names.compactMap { owner[$0] })
    }
}
