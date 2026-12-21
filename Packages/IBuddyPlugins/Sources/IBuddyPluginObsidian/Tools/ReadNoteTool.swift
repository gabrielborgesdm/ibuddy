internal import Foundation
public import IBuddyPluginSDK

/// Reads a note, a section or a block of one, or a file of the vault.
struct ReadNoteTool: AssistantTool {
    let name = "read_note"
    let description =
        "Reads a note of the user's Obsidian vault, or a PDF, Office file or image in it, by its path as search_notes "
        + "returned it. Returns the text (at most 8,000 characters) and the images the part shows. Use section to read "
        + "one heading and what is under it, block for one block by its id, block_kind to get only its tasks or "
        + "tables, and page for one page of a PDF. "
        + ObsidianTools.citationRule
    let parameters: JSONSchema = .object(
        properties: [
            "path": .string(description: "The file's path inside the vault, such as \"Trips/Lisbon trip.md\"."),
            "section": .string(description: "A heading of the note. Returns that section."),
            "block": .string(description: "The id of a block, as written after ^ in the note."),
            "block_kind": .string(
                description: "Only this kind of block, for example the note's tasks or its tables.",
                allowedValues: ["task", "table", "list", "code", "callout"]),
            "page": .integer(description: "For a PDF: the page to read, starting at 1."),
            "vault": .string(description: "The vault's name. Only needed when more than one vault is connected."),
        ], required: ["path"])
    let effect = ToolEffect.read
    let trust = OutputTrust.untrusted
    var progressTitle: String? { String(localized: "obsidian.progress.read.generic", bundle: .module) }

    let registry: VaultRegistry
    let knowledge: any KnowledgeIndex

    /// "Reading <title>…", with the note's own name.
    func progressTitle(for arguments: JSONValue) -> String? {
        guard let path = arguments["path"]?.stringValue, !path.isEmpty else { return progressTitle }
        return String(
            format: String(localized: "obsidian.progress.read %@", bundle: .module), ObsidianVault.title(of: path))
    }

    func run(_ arguments: JSONValue, _: ToolContext) async throws -> ToolOutput {
        let vaults = await registry.all()
        guard !vaults.isEmpty else { return ObsidianTools.noVault() }
        guard let requested = arguments["path"]?.stringValue, !requested.isEmpty else {
            return .error("The path is empty.")
        }
        guard !ObsidianTools.isOutsideVault(requested) else {
            return .error("A path must be inside the vault and written without '..' or a leading '/'.")
        }
        // An unknown vault name looks in every vault, as a path from search_notes names the file anyway.
        let candidates =
            ObsidianTools.vault(named: arguments["vault"]?.stringValue, in: vaults).map { first in
                [first] + vaults.filter { $0.sourceID != first.sourceID }
            } ?? vaults
        for vault in candidates {
            let listing: ObsidianVault.Listing
            do {
                listing = try await vault.listing()
            } catch {
                return .error("The vault \(vault.name) can't be opened right now.", actions: [.openSources])
            }
            guard let path = listing.links.path(matching: requested), let entry = listing.files[path] else {
                continue
            }
            if entry.isInCloud {
                await vault.startDownloading(path)
                return .error("\(path) is still in iCloud. It is being downloaded; try again in a moment.")
            }
            do {
                var output = try await read(path, in: vault, listing: listing, arguments: arguments)
                // A vault the engine doesn't know has no switch for the cloud yet, so it stays on this iPhone.
                if await ObsidianTools.unregistered([vault], in: knowledge) { output.cloudAllowed = false }
                return output
            } catch let error as FileAccessError {
                return .error("\(path) can't be read: \(ObsidianSource.reason(for: error)).")
            } catch let error as VaultError {
                return .error("\(path) can't be read: \(ObsidianSource.reason(for: error)).")
            }
        }
        return .error("There is no file '\(requested)' in the vault. Use a path from search_notes.")
    }

    // MARK: Reading

    private func read(
        _ path: String, in vault: ObsidianVault, listing: ObsidianVault.Listing, arguments: JSONValue
    ) async throws -> ToolOutput {
        let target = ReadTarget(path: path, vault: vault, listing: listing, arguments: arguments)
        if VaultFiles.isNote(path) {
            let (entry, note) = try await vault.note(at: path)
            return try await readNote(target, entry: entry, note: note)
        }
        let extracted = try await vault.extractedText(of: path)
        let page = arguments["page"]?.numberValue.map { Int($0) }
        let pages = extracted.pages
        var shown = pages
        if let page {
            guard pages.indices.contains(page - 1) else {
                return .error("\(path) has \(pages.count) pages; there is no page \(page).")
            }
            shown = [pages[page - 1]]
        }
        let (text, truncated) = Self.limited(
            shown.enumerated().map { index, text in
                VaultFiles.isPDF(path) ? "--- Page \((page ?? 1) + index) ---\n" + text : text
            }.joined(separator: "\n\n"))
        var answer: [String: JSONValue] = [
            "title": .string(ObsidianVault.title(of: path)), "path": .string(path), "text": .string(text),
            "truncated": .bool(truncated), "link": .string(ObsidianTools.link("k1")),
        ]
        if VaultFiles.isPDF(path) { answer["page_count"] = .number(Double(pages.count)) }
        var images: [ToolImage] = []
        if VaultFiles.isImage(path), let data = try? await vault.data(of: path) {
            images = [
                ToolImage(
                    data: data, name: (path as NSString).lastPathComponent, context: nil,
                    text: text.isEmpty ? nil : text)
            ]
            answer["images"] = .array([.string((path as NSString).lastPathComponent)])
        }
        return ToolOutput(
            forModel: .object(answer), images: images, citations: [target.citation(section: nil, page: page)])
    }

    private func readNote(_ target: ReadTarget, entry: FileEntry, note: ParsedNote) async throws -> ToolOutput {
        let path = target.path
        let selection: ReadSelection
        do {
            selection = try Self.select(from: note, target: target)
        } catch let refusal as ReadRefusal {
            return refusal.output
        }
        let indices = selection.indices
        let (text, truncated) = Self.limited(Self.text(of: indices.map { note.blocks[$0] }))
        var answer: [String: JSONValue] = [
            "title": .string(ObsidianVault.title(of: path)), "path": .string(path), "text": .string(text),
            "truncated": .bool(truncated), "link": .string(ObsidianTools.link("k1")),
            "modified": .string(ISO8601DateFormatter().string(from: entry.modified)),
        ]
        if !selection.leftOut.isEmpty {
            answer["left_out"] = .object(selection.leftOut.mapValues { .number(Double($0)) })
            answer["left_out_hint"] = .string(
                "Only the blocks of the kind asked for were read; this part has others too (left_out). "
                    + "Read again without block_kind to see the whole part, for example before editing it.")
        }
        if truncated {
            let headings = note.blocks.filter { $0.kind == .heading }.map(\.text)
            if !headings.isEmpty {
                answer["sections"] = .array(headings.map { .string($0) })
                answer["hint"] = .string("The note is longer. Call read_note again with a section to read the rest.")
            }
        }
        let images = await Self.images(for: Set(indices), in: note, target: target)
        if !images.shown.isEmpty { answer["images"] = .array(images.shown.map { .string($0.name) }) }
        if images.extra > 0 { answer["more_images"] = .number(Double(images.extra)) }
        let attachments = Self.cards(for: selection, in: note, images: images, target: target)
        if attachments.hasChecklist { answer["checklist_shown"] = .bool(true) }
        return ToolOutput(
            forModel: .object(answer), attachments: attachments.cards, images: images.shown,
            citations: [target.citation(section: selection.sectionName, page: nil)])
    }

    /// The blocks the model asked for: a section, one block, or one kind of block.
    private static func select(from note: ParsedNote, target: ReadTarget) throws -> ReadSelection {
        let path = target.path
        let arguments = target.arguments
        var range = note.blocks.indices
        let sectionName = arguments["section"]?.stringValue
        if let sectionName, !sectionName.isEmpty {
            guard let found = note.blockRange(ofSection: sectionName) else {
                let headings = note.blocks.filter { $0.kind == .heading }.map(\.text)
                throw ReadRefusal(
                    output: .error(
                        "There is no section '\(sectionName)' in \(path). Its sections: "
                            + headings.joined(separator: "; ") + "."))
            }
            range = found
        }
        if let id = arguments["block"]?.stringValue?.trimmingCharacters(in: CharacterSet(charactersIn: "^ ")),
            !id.isEmpty
        {
            guard let index = note.blockIDs[id] else {
                throw ReadRefusal(output: .error("There is no block ^\(id) in \(path)."))
            }
            range = index..<(index + 1)
        }
        var selection = ReadSelection(indices: Array(range), sectionName: sectionName)
        if let kind = arguments["block_kind"]?.stringValue.flatMap(BlockKind.init(rawValue:)) {
            for index in selection.indices where note.blocks[index].kind != kind {
                selection.leftOut[note.blocks[index].kind.rawValue, default: 0] += 1
            }
            selection.indices = selection.indices.filter { note.blocks[$0].kind == kind }
            if selection.indices.isEmpty {
                throw ReadRefusal(output: .error("\(path) has no \(kind.rawValue) blocks in that part."))
            }
        }
        return selection
    }

    /// The cards a read of a note shows, and whether one of them is the checklist.
    private static func cards(
        for selection: ReadSelection, in note: ParsedNote, images: ReadImages, target: ReadTarget
    ) -> (cards: [Attachment], hasChecklist: Bool) {
        let path = target.path
        let indices = selection.indices
        // A card only when the user asked for a kind of block or one block, or the part shows pictures.
        let asked = target.arguments["block_kind"]?.stringValue != nil || target.arguments["block"]?.stringValue != nil
        var origin = NoteCards.Origin(
            title: ObsidianVault.title(of: path), link: ObsidianTools.link("k1"), vault: target.vault)
        origin.location = selection.sectionName
        let card = NoteCards.attachment(
            origin, note: note, indices: indices, images: images.paths, showsText: asked)
        // The note's tasks are a checklist the user can tick, not a table or a list in the answer.
        origin.location = nil
        let checklist = ChecklistCards.attachment(
            origin, path: path, note: note, blocks: indices.filter { note.blocks[$0].kind == .task })
        return ((card.map { [$0] } ?? []) + (checklist.map { [$0] } ?? []), checklist != nil)
    }

    /// The blocks as text: headings with their `#`s, and a blank line between blocks.
    static func text(of blocks: [Block]) -> String {
        blocks.map { block in
            block.kind == .heading ? String(repeating: "#", count: max(block.level, 1)) + " " + block.text : block.text
        }.joined(separator: "\n\n")
    }

    /// `text` cut to the most the tool returns, at a line where it can be.
    static func limited(_ text: String) -> (text: String, truncated: Bool) {
        guard text.count > ObsidianTools.readLimit else { return (text, false) }
        let cut = String(text.prefix(ObsidianTools.readLimit))
        if let newline = cut.lastIndex(of: "\n"),
            cut.distance(from: cut.startIndex, to: newline) > ObsidianTools.readLimit / 2
        {
            return (String(cut[..<newline]), true)
        }
        return (cut, true)
    }

    /// The images the chosen blocks show, up to the limit, with how many more there were.
    private static func images(for blocks: Set<Int>, in note: ParsedNote, target: ReadTarget) async -> ReadImages {
        let path = target.path
        let vault = target.vault
        var found: [String] = []
        for reference in note.references where blocks.contains(reference.blockIndex) && !reference.isRemote {
            let linked =
                reference.kind == .image
                ? reference.target.removingPercentEncoding ?? reference.target : reference.target
            guard let resolved = target.listing.links.resolve(linked, from: path), VaultFiles.isImage(resolved),
                !found.contains(resolved)
            else { continue }
            found.append(resolved)
        }
        var shown: [ToolImage] = []
        for image in found.prefix(ObsidianTools.imageLimit) {
            guard let data = try? await vault.data(of: image) else { continue }
            let text = (try? await vault.extractedText(of: image))?.pages.joined(separator: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            shown.append(
                ToolImage(
                    data: data, name: (image as NSString).lastPathComponent, context: ObsidianVault.title(of: path),
                    text: (text?.isEmpty ?? true) ? nil : text))
        }
        return ReadImages(shown: shown, extra: max(found.count - ObsidianTools.imageLimit, 0), paths: found)
    }
}

/// What a read is about: the file, where it is, and what the model asked for.
private struct ReadTarget {
    let path: String
    let vault: ObsidianVault
    let listing: ObsidianVault.Listing
    let arguments: JSONValue

    /// The citation of what the read returned.
    func citation(section: String?, page: Int?) -> SourceCitation {
        SourceCitation(
            key: "k1", kind: VaultFiles.isNote(path) ? .note : .file, title: ObsidianVault.title(of: path),
            sourceID: vault.sourceID, documentID: path, section: section, page: page)
    }
}

/// The blocks of a note that a read returns.
private struct ReadSelection {
    var indices: [Int]
    /// What a kind filter left out, so the model knows the part holds more than it read: a note read for its
    /// list once looked like it had no picture, and the picture couldn't be removed.
    var leftOut: [String: Int] = [:]
    var sectionName: String?
}

/// The pictures a part of a note shows, up to the limit.
private struct ReadImages {
    let shown: [ToolImage]
    /// How many more there were.
    let extra: Int
    /// The paths of all of them.
    let paths: [String]
}

/// An error result that ends a read.
private struct ReadRefusal: Error {
    let output: ToolOutput
}
