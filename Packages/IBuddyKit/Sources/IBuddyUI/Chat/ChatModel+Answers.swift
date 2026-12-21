internal import Foundation
internal import IBuddyCore
internal import IBuddyDesignSystem

// What the chat works out from its items, as functions of them, so `ChatModel` keeps only the state.

extension ChatModel {
    /// Works out, for each answer, whether its turn's action row goes under it, and what the row copies.
    ///
    /// While an answer streams in, only its own turn changes, so when `previousTurnStart` says the turns before it
    /// are already in `previous`, only that turn is worked out again.
    ///
    /// - Returns: The contexts, and where the streaming turn starts, to pass back as `previousTurnStart` next time.
    static func answerContexts(
        of items: [ChatItem], isStreaming: Bool, previous: [UUID: AnswerContext], previousTurnStart: Int?
    ) -> (contexts: [UUID: AnswerContext], streamingTurnStart: Int?) {
        let lastStart = items.lastIndex(where: \.isUser) ?? 0
        var result: [UUID: AnswerContext] = [:]
        var index = 0
        if isStreaming, previousTurnStart == lastStart {
            result = previous
            for item in items[lastStart...] { result[item.id] = nil }
            index = lastStart
        }
        while index < items.count {
            var end = index + 1
            while end < items.count, !items[end].isUser { end += 1 }
            for (id, context) in contexts(of: items[index..<end], ended: !(isStreaming && end == items.count)) {
                result[id] = context
            }
            index = end
        }
        return (result, isStreaming ? lastStart : nil)
    }

    /// The contexts of one turn's answers: whether the action row goes under each, and what it copies.
    ///
    /// A turn is everything after a user message up to the next one, and its answers are all the answer text in it.
    /// The row goes under the last answer. While the turn runs, its text isn't joined: Copy and Share wait for it
    /// to end, and joining on every streamed fragment would be wasted work.
    static func contexts(of turn: ArraySlice<ChatItem>, ended: Bool) -> [(UUID, AnswerContext)] {
        let answers = turn.filter { $0.assistantText != nil }
        let text = ended ? answers.compactMap(\.assistantText).joined(separator: "\n\n") : ""
        let label = ModelLabel.text(for: answers.last?.model)
        let sources =
            // Once the turn ends, only the notes the answer links to: its searches return more than it uses.
            noteSourceItems(
                of: ended
                    ? NoteCitation.linked(answers.flatMap(\.noteSources), in: text) : answers.flatMap(\.noteSources))
            + sources(of: answers.flatMap(\.sources))
        return answers.map { answer in
            (
                answer.id,
                AnswerContext(
                    isLastOfTurn: answer.id == answers.last?.id, turnText: text, modelLabel: label, turnEnded: ended,
                    sources: sources)
            )
        }
    }

    /// A turn's cited pages as the Sources list shows them: each page once, in the order first cited.
    static func sources(of citations: [WebCitation]) -> [SourceItem] {
        var seen: Set<String> = []
        return citations.filter { seen.insert($0.pageKey).inserted }.map { SourceItem(url: $0.url, title: $0.title) }
    }

    /// A turn's cited notes and files as the Sources list shows them: each once, in the order first cited.
    static func noteSourceItems(of notes: [NoteCitation]) -> [SourceItem] {
        var seen: Set<String> = []
        return notes.filter { seen.insert($0.id).inserted }.map {
            SourceItem(
                sourceID: $0.id, kind: $0.kind == .file ? .file : .note, title: $0.title, location: $0.locationLabel)
        }
    }

    /// Keeps a note or a file the running turn cited on its latest answer, or in `pending` until it has one.
    static func cite(_ citation: NoteCitation, in items: inout [ChatItem], pending: inout [NoteCitation]) {
        let turnStart = (items.lastIndex { $0.isUser }).map { $0 + 1 } ?? 0
        guard let index = items[turnStart...].lastIndex(where: { $0.assistantText != nil }) else {
            if !pending.contains(citation) { pending.append(citation) }
            return
        }
        guard !items[index].noteSources.contains(citation) else { return }
        items[index].noteSources.append(citation)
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
