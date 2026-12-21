internal import Foundation
public import IBuddyPluginSDK
public import SwiftUI

/// Turns parts of a note into the card the chat shows, and draws it.
///
/// The card's payload holds only what is shown: a table's first rows and its length, a code block's first
/// lines and its length. The note's preview has the rest. Pictures are paths, read when the card appears.
enum NoteCards {
    static let kind = "obsidian.note"

    /// What a card is of: the note or file, and the part of it, named so the card can link back.
    struct Origin {
        let title: String
        /// The heading the card's part is under, if it is a section.
        var location: String?
        let link: String
        let vault: ObsidianVault
    }

    /// The card for `indices` of `note`, or `nil` when there is nothing to show.
    static func attachment(
        _ origin: Origin, note: ParsedNote, indices: [Int], images: [String], showsText: Bool
    ) -> Attachment? {
        let blocks = showsText ? Self.blocks(of: note, indices: indices) : []
        guard !blocks.isEmpty || !images.isEmpty else { return nil }
        var payload: [String: JSONValue] = [
            "title": .string(origin.title), "link": .string(origin.link), "vault": .string(origin.vault.sourceID),
            "blocks": .array(blocks), "images": .array(images.prefix(24).map { .string($0) }),
        ]
        if let location = origin.location, !location.isEmpty { payload["location"] = .string(location) }
        return Attachment(kind: kind, title: origin.title, payload: .object(payload))
    }

    // MARK: Blocks

    /// - Parameters:
    ///   - note: The parsed note.
    ///   - indices: The indices of the passages to show.
    ///   - capped: Whether the blocks are cut to what a card can hold.
    ///   - includingTasks: Whether task lists are blocks. The chat shows them as a checklist card, so only the
    ///     note's preview has them here.
    /// - Returns: The card blocks.
    static func blocks(
        of note: ParsedNote, indices: [Int], capped: Bool = true, includingTasks: Bool = false
    )
        -> [JSONValue]
    {
        var result: [JSONValue] = []
        var markdown: [String] = []
        func flush() {
            guard !markdown.isEmpty else { return }
            result.append(.object(["kind": .string("markdown"), "text": .string(markdown.joined(separator: "\n\n"))]))
            markdown = []
        }
        for index in indices {
            let block = note.blocks[index]
            switch block.kind {
            case .heading:
                markdown.append(String(repeating: "#", count: max(block.level, 1)) + " " + block.text)
            case .paragraph, .list:
                markdown.append(display(block.text, references: note.references.filter { $0.blockIndex == index }))
            case .callout:
                markdown.append(quote(block.text))
            case .task:
                guard includingTasks else { continue }
                flush()
                result += taskGroups(block.text)
            case .table:
                flush()
                if let table = table(block.text, capped: capped) { result.append(table) }
            case .code:
                flush()
                result.append(code(block.text, capped: capped))
            case .image, .page:
                break
            }
        }
        flush()
        return result
    }

    /// Text where a remote image is a link, not a picture, and a picture of the vault is left to the thumbnails.
    static func display(_ text: String, references: [NoteReference]) -> String {
        var result = text
        for reference in references where reference.kind == .image {
            let marker = "[image: \(reference.label)]"
            if reference.isRemote {
                result = result.replacingOccurrences(
                    of: marker,
                    with: "[\(reference.label.isEmpty ? reference.target : reference.label)](\(reference.target))")
            } else {
                result = result.replacingOccurrences(of: marker, with: "")
            }
        }
        // A picture embedded with ![[…]] is shown as a thumbnail below.
        let lines = result.components(separatedBy: "\n").filter {
            !($0.trimmingCharacters(in: .whitespaces).hasPrefix("[image: ") && $0.hasSuffix("]"))
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "Visa (warning)\nNeeds a photo" as a quote with a bold title.
    static func quote(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        var head = lines.removeFirst()
        if let open = head.lastIndex(of: "("), head.hasSuffix(")") {
            head = String(head[..<open]).trimmingCharacters(in: .whitespaces)
        }
        return (["**\(head)**"] + lines).map { "> " + $0 }.joined(separator: "\n")
    }

    private static func taskGroups(_ text: String) -> [JSONValue] {
        var tasks: [JSONValue] = []
        for line in text.components(separatedBy: "\n") {
            guard let match = line.firstMatch(of: #/^\s*(?:[-*+]|\d+[.)])\s+\[([ xX])\]\s*(.*)$/#) else { continue }
            tasks.append(
                .object(["text": .string(String(match.2)), "done": .bool(match.1.lowercased() == "x")]))
        }
        return tasks.isEmpty ? [] : [.object(["kind": .string("tasks"), "items": .array(tasks)])]
    }

    private static func table(_ text: String, capped: Bool) -> JSONValue? {
        let lines = text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard lines.count >= 2 else { return nil }
        let rows = lines.dropFirst(2).map(cells)
        return .object([
            "kind": .string("table"), "header": .array(cells(lines[0]).map { .string($0) }),
            "rows": .array(rows.prefix(capped ? 20 : rows.count).map { .array($0.map { .string($0) }) }),
            "total": .number(Double(rows.count)),
        ])
    }

    private static func cells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func code(_ text: String, capped: Bool) -> JSONValue {
        var lines = text.components(separatedBy: "\n")
        let language = lines.first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "`~ ")) } ?? ""
        if !lines.isEmpty { lines.removeFirst() }
        if let last = lines.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("```") || last.hasPrefix("~~~") {
            lines.removeLast()
        }
        var object: [String: JSONValue] = [
            "kind": .string("code"), "lines": .array(lines.prefix(capped ? 40 : lines.count).map { .string($0) }),
            "total": .number(Double(lines.count)),
        ]
        if !language.isEmpty { object["language"] = .string(language) }
        return .object(object)
    }

    /// What the card shows, read from the payload.
    static func content(of payload: JSONValue) -> NoteCardContent {
        var blocks: [NoteBlock] = []
        for (index, block) in (payload["blocks"]?.arrayValue ?? []).enumerated() {
            switch block["kind"]?.stringValue {
            case "markdown": blocks.append(.markdown(id: index, block["text"]?.stringValue ?? ""))
            case "table":
                let rows = (block["rows"]?.arrayValue ?? []).map { ($0.arrayValue ?? []).compactMap(\.stringValue) }
                blocks.append(
                    .table(
                        id: index,
                        NoteTable(
                            header: (block["header"]?.arrayValue ?? []).compactMap(\.stringValue), rows: rows,
                            totalRows: block["total"]?.numberValue.map { Int($0) })))
            case "code":
                blocks.append(
                    .code(
                        id: index,
                        NoteCode(
                            language: block["language"]?.stringValue,
                            lines: (block["lines"]?.arrayValue ?? []).compactMap(\.stringValue),
                            totalLines: block["total"]?.numberValue.map { Int($0) })))
            case "tasks":
                let items = (block["items"]?.arrayValue ?? []).enumerated().map { offset, item in
                    NoteTask(id: offset, text: item["text"]?.stringValue ?? "", isDone: item["done"]?.boolValue == true)
                }
                blocks.append(.tasks(id: index, items))
            default: break
            }
        }
        let title = payload["title"]?.stringValue ?? ""
        let images = (payload["images"]?.arrayValue ?? []).compactMap(\.stringValue).map {
            VaultImage(id: $0, name: ($0 as NSString).lastPathComponent, noteTitle: title)
        }
        let prefix = "ibuddy-source://"
        let link = payload["link"]?.stringValue
        return NoteCardContent(
            title: title, location: payload["location"]?.stringValue, blocks: blocks, images: images,
            sourceID: link.flatMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil })
    }
}

/// Draws the note card from its attachment.
struct ObsidianRenderer: ResultRenderer {
    let registry: VaultRegistry

    var kinds: Set<String> { [NoteCards.kind, ChecklistCards.kind] }

    @MainActor
    func card(for attachment: Attachment) -> AnyView {
        if attachment.kind == ChecklistCards.kind {
            return AnyView(ChecklistCardView(attachment: attachment, registry: registry))
        }
        return AnyView(NoteCardView(attachment: attachment, registry: registry))
    }
}

struct NoteCardView: View {
    let attachment: Attachment
    let registry: VaultRegistry

    var body: some View {
        let payload = attachment.payload
        let vaultID = payload["vault"]?.stringValue ?? ""
        NoteBlockCard(
            NoteCards.content(of: payload),
            imageLoader: IBImageLoader { path in
                await registry.vault(vaultID)?.thumbnail(of: path)
            })
    }
}
