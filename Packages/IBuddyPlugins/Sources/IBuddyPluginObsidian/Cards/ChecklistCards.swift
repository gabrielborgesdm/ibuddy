internal import CryptoKit
internal import Foundation
public import IBuddyPluginSDK
internal import Synchronization

/// The checklist card of a note's tasks (design decision 18 of `add-obsidian-knowledge`): what goes in the
/// payload, how a task's line is found again, and how one is ticked.
enum ChecklistCards {
    static let kind = "obsidian.checklist"
    /// The most lists a card holds, and the most tasks in each.
    ///
    /// The rest are in the note.
    static let maxLists = 2
    static let maxTasks = 30

    /// A task as the note has it on one line.
    struct Line: Equatable {
        /// The line's index in the note, from 0.
        var index: Int
        /// The task's text, as Markdown.
        var text: String
        var isDone: Bool
        /// Identifies the line without its box, so ticking it elsewhere doesn't make it a different task.
        var hash: String
    }

    // SAFETY: a compiled regex literal is immutable after it is made and is only ever matched against, never changed;
    // the compiler can't see that `Regex` is safe to share between threads, so it is marked here.
    nonisolated(unsafe) private static let taskPattern = #/^(\s*(?:[-*+]|\d+[.)])\s+\[)([ xX])(\]\s*)(.*)$/#

    /// The task on `line`, if it is one.
    static func parse(_ line: String, index: Int) -> Line? {
        guard let match = line.wholeMatch(of: taskPattern) else { return nil }
        return Line(
            index: index, text: display(String(match.4)), isDone: match.2 != " ", hash: hash(of: line))
    }

    /// A hash of the line with its box taken as empty and its trailing spaces cut.
    static func hash(of line: String) -> String {
        var normalized = line.replacingOccurrences(of: "\r", with: "")
        if let match = normalized.wholeMatch(of: taskPattern) {
            normalized = String(match.1) + " " + String(match.3) + String(match.4)
        }
        normalized = normalized.precomposedStringWithCanonicalMapping
        while normalized.last?.isWhitespace == true { normalized.removeLast() }
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// A task's text for the card: no `^block-id`, links as their label, highlights without their marks.
    static func display(_ raw: String) -> String {
        var text = raw
        text = text.replacing(#/\s\^[A-Za-z0-9-]+\s*$/#, with: "")
        text = text.replacing(#/%%.*?%%/#, with: "")
        text = text.replacing(#/\[\[([^\]|]*)\|([^\]]*)\]\]/#) { String($0.output.2) }
        text = text.replacing(#/\[\[([^\]#]*)(?:#[^\]]*)?\]\]/#) { String($0.output.1) }
        text = text.replacing(#/==([^=\n]+)==/#) { String($0.output.1) }
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// The task lines of the block `index`, for the lists a card holds.
    static func tasks(ofBlock index: Int, in note: ParsedNote) -> [Line] {
        let block = note.blocks[index]
        guard let start = block.location.lineStart, let end = block.location.lineEnd, start >= 1 else { return [] }
        let lines = note.rawLines
        return (start - 1..<min(end, lines.count)).compactMap { parse(lines[$0], index: $0) }
    }

    // MARK: The payload

    /// The card for the task blocks `blocks` of `note`, or `nil` when they hold no tasks.
    static func attachment(_ origin: NoteCards.Origin, path: String, note: ParsedNote, blocks: [Int]) -> Attachment? {
        var lists: [JSONValue] = []
        var total = 0
        var shown = 0
        for block in blocks {
            let lines = tasks(ofBlock: block, in: note)
            guard !lines.isEmpty else { continue }
            total += lines.count
            guard lists.count < maxLists else { continue }
            let taken = lines.prefix(maxTasks)
            shown += taken.count
            var list: [String: JSONValue] = [
                "tasks": .array(
                    taken.map {
                        .object([
                            "text": .string($0.text), "done": .bool($0.isDone), "line": .number(Double($0.index)),
                            "hash": .string($0.hash),
                        ])
                    })
            ]
            if let heading = note.headingPath(at: block).last { list["heading"] = .string(heading) }
            lists.append(.object(list))
        }
        guard !lists.isEmpty else { return nil }
        return Attachment(
            kind: kind, title: origin.title,
            payload: .object([
                "title": .string(origin.title), "path": .string(path), "vault": .string(origin.vault.sourceID),
                "vaultName": .string(origin.vault.name), "link": .string(origin.link), "lists": .array(lists),
                "more": .number(Double(total - shown)),
            ]))
    }

    // MARK: Finding and ticking a line

    /// The index of the line of `lines` that is the task the card was built from: at the same place when it still
    /// has the same text, otherwise the one line anywhere that has it. `nil` when there is none, or more than one.
    static func locate(hash: String, near index: Int, in lines: [String]) -> Int? {
        if lines.indices.contains(index), parse(lines[index], index: index)?.hash == hash { return index }
        let found = lines.indices.filter { parse(lines[$0], index: $0)?.hash == hash }
        return found.count == 1 ? found[0] : nil
    }

    /// `text` with the box of the task `hash` flipped, and whether that task is done now.
    ///
    /// - Throws: ``WriteTools/Stop/changed`` when the task's line isn't in the text any more.
    static func toggled(_ text: String, hash: String, near index: Int) throws -> (text: String, isDone: Bool) {
        var lines = text.components(separatedBy: "\n")
        guard let at = locate(hash: hash, near: index, in: lines), let match = lines[at].wholeMatch(of: taskPattern)
        else { throw WriteTools.Stop.changed }
        let done = match.2 == " "
        lines[at] = String(match.1) + (done ? "x" : " ") + String(match.3) + String(match.4)
        return (lines.joined(separator: "\n"), done)
    }
}
