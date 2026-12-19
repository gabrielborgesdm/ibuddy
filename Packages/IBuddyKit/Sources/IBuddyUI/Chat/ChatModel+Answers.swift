internal import Foundation

extension ChatModel {
    /// The contexts of one turn's answers.
    static func contexts(of turn: ArraySlice<ChatItem>, ended: Bool) -> [(UUID, AnswerContext)] {
        let answers = turn.filter { $0.assistantText != nil }
        let text = ended ? answers.compactMap(\.assistantText).joined(separator: "\n\n") : ""
        let label = ModelLabel.text(for: answers.last?.model)
        return answers.map { answer in
            (
                answer.id,
                AnswerContext(
                    isLastOfTurn: answer.id == answers.last?.id, turnText: text, modelLabel: label, turnEnded: ended)
            )
        }
    }

    /// `markdown` without its markup.
    static func plainText(of markdown: String) -> String {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let attributed = try? AttributedString(markdown: markdown, options: options) else { return markdown }
        return String(attributed.characters)
    }
}
