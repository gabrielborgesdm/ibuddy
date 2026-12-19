internal import Foundation
internal import IBuddyCore
internal import IBuddyDesignSystem

// What the chat works out from its items, as functions of them, so `ChatModel` keeps only the state.

extension ChatModel {
    /// Works out, for each answer, whether its turn's action row goes under it, and what the row copies.
    ///
    /// A turn is everything after a user message up to the next one, and its answers are all the answer text in
    /// it. The row goes under the last answer, once the turn has ended.
    static func answerContexts(of items: [ChatItem], isStreaming: Bool) -> [UUID: AnswerContext] {
        var result: [UUID: AnswerContext] = [:]
        var index = 0
        while index < items.count {
            var end = index + 1
            while end < items.count, !items[end].isUser { end += 1 }
            let answers = items[index..<end].filter { $0.assistantText != nil }
            let ended = !(isStreaming && end == items.count)
            let text = answers.compactMap(\.assistantText).joined(separator: "\n\n")
            let label = ModelLabel.text(for: answers.last?.model)
            let sources = sources(of: answers.flatMap(\.sources))
            for answer in answers {
                result[answer.id] = AnswerContext(
                    isLastOfTurn: answer.id == answers.last?.id, turnText: text, modelLabel: label, turnEnded: ended,
                    sources: sources)
            }
            index = end
        }
        return result
    }

    /// A turn's cited pages as the Sources list shows them: each page once, in the order first cited.
    static func sources(of citations: [WebCitation]) -> [SourceItem] {
        var seen: Set<String> = []
        return citations.filter { seen.insert($0.pageKey).inserted }.map { SourceItem(url: $0.url, title: $0.title) }
    }

    /// Keeps a page the running turn cited on its latest answer, or in `pending` until the turn has one.
    static func cite(_ citation: WebCitation, in items: inout [ChatItem], pending: inout [WebCitation]) {
        let turnStart = (items.lastIndex { $0.isUser }).map { $0 + 1 } ?? 0
        guard let index = items[turnStart...].lastIndex(where: { $0.assistantText != nil }) else {
            if !pending.contains(where: { $0.pageKey == citation.pageKey }) { pending.append(citation) }
            return
        }
        guard !items[index].sources.contains(where: { $0.pageKey == citation.pageKey }) else { return }
        items[index].sources.append(citation)
    }

    /// `markdown` without its markup.
    static func plainText(of markdown: String) -> String {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let attributed = try? AttributedString(markdown: markdown, options: options) else { return markdown }
        return String(attributed.characters)
    }
}
