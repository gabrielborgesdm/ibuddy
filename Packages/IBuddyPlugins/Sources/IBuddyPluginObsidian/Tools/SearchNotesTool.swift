internal import Foundation
public import IBuddyPluginSDK

/// Searches the vault by meaning and by words.
struct SearchNotesTool: AssistantTool {
    let name = "search_notes"
    let description =
        "Searches the user's Obsidian vault (notes, PDFs, Office files and images) and returns the best passages. "
        + "Use it whenever the user asks about their notes, documents or files. Write the query yourself, in the "
        + "language the notes are likely written in, with the words that would appear in the answer. "
        + "Use kind \"note\" to find which note is about something, and \"passage\" (the default) to find an "
        + "answer. Narrow the search with folder, tag, from, to or block_kind only when the user asked for it. "
        + ObsidianTools.citationRule
    let parameters: JSONSchema = .object(
        properties: [
            "query": .string(description: "What to look for, as a short question or a few key words."),
            "kind": .string(
                description: "\"passage\" (default) returns the matching passages; \"note\" returns whole notes.",
                allowedValues: ["passage", "note"]),
            "folder": .string(description: "Only files in this folder of the vault, such as \"Trips\"."),
            "tag": .string(description: "Only notes with this tag, without the #."),
            "from": .string(description: "Only files changed on or after this date, such as 2026-03-01."),
            "to": .string(description: "Only files changed on or before this date."),
            "block_kind": .string(
                description:
                    "\"any\" (the default) unless the user asked for tables or tasks; then \"table\" or \"task\". "
                    + "A note that is a list is only found with \"any\".",
                allowedValues: ["any"] + BlockKind.allCases.map(\.rawValue)),
            "vault": .string(description: "The vault's name. Only needed when more than one vault is connected."),
        ], required: ["query"])
    let effect = ToolEffect.read
    // Notes can hold text written by other people, such as a pasted email or a web clipping.
    let trust = OutputTrust.untrusted
    var progressTitle: String? { String(localized: "obsidian.progress.search", bundle: .module) }

    let registry: VaultRegistry
    let knowledge: any KnowledgeIndex

    func run(_ arguments: JSONValue, _ context: ToolContext) async throws -> ToolOutput {
        let vaults = await registry.all()
        guard !vaults.isEmpty else { return ObsidianTools.noVault() }
        guard let query = arguments["query"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
            !query.isEmpty
        else { return .error("The query is empty.") }
        var request = SearchRequest(
            query: query, kind: arguments["kind"]?.stringValue == "note" ? .note : .passage,
            folder: arguments["folder"]?.stringValue, tag: arguments["tag"]?.stringValue,
            from: ObsidianTools.date(arguments["from"]?.stringValue, in: context.timeZone),
            to: ObsidianTools.date(arguments["to"]?.stringValue, in: context.timeZone, endOfDay: true),
            blockKind: arguments["block_kind"]?.stringValue.flatMap { $0 == "any" ? nil : BlockKind(rawValue: $0) })
        request.limit = 5
        let results = try await knowledge.search(request)
        // A vault the engine doesn't know has no switch for the cloud yet, so this answer stays on this iPhone.
        let isRestricted = await ObsidianTools.unregistered(vaults, in: knowledge)
        guard !results.hits.isEmpty else {
            var answer: [String: JSONValue] = [
                "count": .number(0),
                "note": .string("Nothing in the vault matched. Try other words, or another language."),
            ]
            if let reason = results.wordsOnlyReason { answer["searched_by_words_only"] = .string(reason.message) }
            return ToolOutput(
                forModel: .object(answer), cloudAllowed: isRestricted ? false : nil,
                wordsOnlyReason: results.wordsOnlyReason)
        }
        let (items, citations) = Self.items(for: results.hits, in: vaults)
        var answer: [String: JSONValue] = ["count": .number(Double(items.count)), "results": .array(items)]
        if let reason = results.wordsOnlyReason { answer["searched_by_words_only"] = .string(reason.message) }
        // A card only when the user asked for tasks: a search for something else that happens to pass a task list
        // put an unrelated checklist in the chat.
        let checklists =
            request.blockKind == .task ? await Self.checklists(for: results.hits, keys: citations, in: vaults) : []
        if !checklists.isEmpty { answer["checklist_shown"] = .bool(true) }
        return ToolOutput(
            forModel: .object(answer), attachments: checklists, cloudAllowed: isRestricted ? false : nil,
            citations: citations,
            wordsOnlyReason: results.wordsOnlyReason)
    }

    /// What the model is told about each hit, and the citation that stands for it.
    private static func items(
        for hits: [KnowledgeHit], in vaults: [ObsidianVault]
    ) -> (items: [JSONValue], citations: [SourceCitation]) {
        var citations: [SourceCitation] = []
        var items: [JSONValue] = []
        for (index, hit) in hits.enumerated() {
            let key = "k\(index + 1)"
            let kind: SourceCitation.Kind = VaultFiles.isNote(hit.documentID) ? .note : .file
            citations.append(
                SourceCitation(
                    key: key, kind: kind, title: hit.title, sourceID: hit.sourceID, documentID: hit.documentID,
                    section: hit.headingPath.isEmpty ? nil : hit.headingPath.joined(separator: " > "),
                    page: hit.location.page))
            var item: [String: JSONValue] = [
                "title": .string(hit.title), "path": .string(hit.documentID), "text": .string(hit.excerpt),
                "block": .string(hit.blockKind.rawValue), "link": .string(ObsidianTools.link(key)),
                "semantic": .bool(hit.semantic),
            ]
            if !hit.headingPath.isEmpty { item["section"] = .string(hit.headingPath.joined(separator: " > ")) }
            if let page = hit.location.page { item["page"] = .number(Double(page)) }
            if vaults.count > 1, let vault = vaults.first(where: { $0.sourceID == hit.sourceID }) {
                item["vault"] = .string(vault.name)
            }
            items.append(.object(item))
        }
        return (items, citations)
    }

    /// A checklist card for each of the first two notes whose task lists the search found.
    private static func checklists(
        for hits: [KnowledgeHit], keys: [SourceCitation], in vaults: [ObsidianVault]
    ) async -> [Attachment] {
        var cards: [Attachment] = []
        var seen = Set<String>()
        for (hit, citation) in zip(hits, keys) where hit.blockKind == .task && VaultFiles.isNote(hit.documentID) {
            guard cards.count < 2, seen.insert(hit.sourceID + hit.documentID).inserted,
                let vault = vaults.first(where: { $0.sourceID == hit.sourceID }),
                let (_, note) = try? await vault.note(at: hit.documentID)
            else { continue }
            // The task blocks the hits are in; a hit with no place in the note stands for the note's tasks.
            let tasks = note.blocks.indices.filter { note.blocks[$0].kind == .task }
            let matching = tasks.filter { index in
                guard let line = hit.location.lineStart, let start = note.blocks[index].location.lineStart,
                    let end = note.blocks[index].location.lineEnd
                else { return note.headingPath(at: index) == hit.headingPath }
                return (start...max(start, end)).contains(line)
            }
            let origin = NoteCards.Origin(title: hit.title, link: ObsidianTools.link(citation.key), vault: vault)
            if let card = ChecklistCards.attachment(
                origin, path: hit.documentID, note: note, blocks: matching.isEmpty ? tasks : matching)
            {
                cards.append(card)
            }
        }
        return cards
    }
}
