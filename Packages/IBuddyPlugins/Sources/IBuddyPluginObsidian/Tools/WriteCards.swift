internal import Foundation
public import IBuddyPluginSDK

/// The before/after lines a write confirmation shows: pure functions of the note's text (`\n` line endings).
enum WritePreview {
    /// The most lines of context shown on each side of a change.
    static let context = 3
    /// The most changed lines shown on each side before the rest is left out.
    static let limit = 40

    /// The lines that differ between `before` and `after`, with up to three unchanged lines around them.
    ///
    /// The two texts are compared from both ends, so one contiguous change (an insertion, a replacement, a removal)
    /// shows as removed lines then added lines, and anything further away shows as a skipped run.
    static func lines(before: String, after: String) -> [ChangeLine] {
        let old = split(before)
        let new = split(after)
        var head = 0
        while head < old.count, head < new.count, old[head] == new[head] { head += 1 }
        var tail = 0
        while tail < old.count - head, tail < new.count - head, old[old.count - 1 - tail] == new[new.count - 1 - tail] {
            tail += 1
        }
        let removed = Array(old[head..<(old.count - tail)])
        let added = Array(new[head..<(new.count - tail)])
        guard !removed.isEmpty || !added.isEmpty else { return [] }

        var result: [ChangeLine] = []
        if head > context { result.append(ChangeLine(.skipped)) }
        result += old[max(0, head - context)..<head].map { ChangeLine(.context, $0) }
        result += capped(removed, .removed)
        result += capped(added, .added)
        let after = old[(old.count - tail)...]
        result += after.prefix(context).map { ChangeLine(.context, $0) }
        if after.count > context { result.append(ChangeLine(.skipped)) }
        return result
    }

    private static func capped(_ lines: [String], _ kind: ChangeLine.Kind) -> [ChangeLine] {
        guard lines.count > limit else { return lines.map { ChangeLine(kind, $0) } }
        return lines.prefix(limit).map { ChangeLine(kind, $0) } + [ChangeLine(.skipped)]
    }

    private static func split(_ text: String) -> [String] {
        var lines = text.isEmpty ? [] : text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    /// What adding `text` to a note shows.
    ///
    /// A note that doesn't exist yet shows nothing: it is created, not changed.
    static func appending(_ text: String, to note: String?, under heading: String?) -> [ChangeLine] {
        guard let note else { return [] }
        let decomposed = note != note.precomposedStringWithCanonicalMapping
        let addition = decomposed ? text.decomposedStringWithCanonicalMapping : text
        return lines(before: note, after: NoteEditor.appending(addition, to: note, under: heading))
    }

    /// What replacing the one place `find` is with `replacement` shows, or nothing when that can't be done.
    static func replacing(_ find: String, with replacement: String, in note: String) -> [ChangeLine] {
        guard let after = try? NoteEditor.replacing(find, with: replacement, in: note) else { return [] }
        return lines(before: note, after: after)
    }
}

/// Builds the cards of the write tools: title, symbol, fields, the preview of the change and the Markdown text.
enum WriteCards {
    /// Where the vault writes show their words.
    static func word(_ key: String.LocalizationValue) -> String { String(localized: key, bundle: .module) }

    /// The key the Markdown field comes back under.
    static let textKey = "text"

    /// A note's name for the card: its title, and the folder when it isn't at the root.
    static func noteName(_ target: NoteTarget) -> String {
        let title = WriteSummaries.visible(target.title)
        guard !target.folder.isEmpty else { return title }
        return String(format: word("obsidian.card.noteIn %1$@ %2$@"), title, WriteSummaries.visible(target.folder))
    }

    /// The lines the card shows above the text: Note, Vault (when more than one is connected) and Section.
    static func readOnly(
        note: String, opened: WriteTools.Opened, heading: String?
    ) -> [ConfirmationDetails.Field] {
        var lines = [ConfirmationDetails.Field(label: word("obsidian.card.field.note"), value: note)]
        if opened.connectedCount > 1 {
            lines.append(
                ConfirmationDetails.Field(
                    label: word("obsidian.card.field.vault"), value: WriteSummaries.visible(opened.vault.name)))
        }
        if let heading, !heading.isEmpty {
            let name = heading.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespaces))
            lines.append(
                ConfirmationDetails.Field(
                    label: word("obsidian.card.field.section"), value: WriteSummaries.visible(name)))
        }
        return lines
    }

    /// What a write's card says, before its preview.
    struct Card {
        /// What the confirmation says in one line.
        let summary: String
        /// The card's title.
        let title: String
        /// The card's SF Symbol.
        let symbol: String
        /// The button that approves.
        let action: ConfirmationAction
        /// The fields the user reads and can't change.
        let readOnly: [ConfirmationDetails.Field]
        /// The label of the Markdown field.
        let textLabel: String
        /// The Markdown field's value, or `nil` for a card that has none (a removal).
        let text: String?
        /// Whether the text can't be empty.
        var textIsRequired = true
        /// The files the card shows.
        var files: [ConfirmationForm.File] = []
    }

    /// The card for a write.
    ///
    /// - Parameters:
    ///   - card: What the card says.
    ///   - preview: The lines the card shows for a given text. It is also the card's live preview.
    /// - Returns: The confirmation.
    static func confirmation(
        _ card: Card, preview: @escaping @Sendable (String) -> [ChangeLine]
    ) -> ToolConfirmation {
        let (text, textKey) = (card.text, Self.textKey)
        let fields: [ConfirmationForm.Field] =
            text.map {
                [
                    .init(
                        key: textKey, label: card.textLabel, kind: .markdown, value: $0, isRequired: card.textIsRequired
                    )
                ]
            }
            ?? []
        let live: ConfirmationForm.LivePreview? =
            text == nil ? nil : ConfirmationForm.LivePreview { values in preview(values[textKey] ?? "") }
        let form = ConfirmationForm(readOnly: card.readOnly, fields: fields, files: card.files, livePreview: live)
        return ToolConfirmation(
            summary: card.summary, title: card.title, symbol: card.symbol, action: card.action,
            details: ConfirmationDetails(form: form, changes: preview(text ?? "")))
    }
}
