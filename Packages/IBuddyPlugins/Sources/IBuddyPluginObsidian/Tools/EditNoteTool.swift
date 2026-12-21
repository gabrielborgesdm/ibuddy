internal import Foundation
public import IBuddyPluginSDK

/// Changes one exact passage of a note.
struct EditNoteTool: AssistantTool {
    let name = "edit_note"
    let description =
        "Changes one passage of a note in the user's Obsidian vault: find is the exact text now in the note, replace is "
        + "what it becomes. Only changes text that is already in the note. To add a line or an item, use add_to_note. "
        + "find must occur exactly once, so quote enough of it; use read_note first to see the note. "
        + "To tick a task, change \"- [ ] task\" to \"- [x] task\". An empty replace removes find, and find must then "
        + "be a whole line. The user is asked to confirm the change first."
    let parameters: JSONSchema = .object(
        properties: [
            "path": .string(description: "The note's path inside the vault, as search_notes returned it."),
            "find": .string(description: "The exact text now in the note. It must occur once."),
            "replace": .string(description: "What replaces it. Empty removes the line find."),
            "vault": .string(description: "The vault's name. Only needed when more than one vault is connected."),
        ], required: ["path", "find", "replace"])
    let effect = ToolEffect.write
    let trust = OutputTrust.trusted
    let alwaysAllowable = false

    let registry: VaultRegistry
    let knowledge: any KnowledgeIndex

    // MARK: Words for the user

    /// Removing a line, or replacing a passage with much less than it (under a quarter of its length), loses text.
    func isDestructive(for arguments: JSONValue) -> Bool {
        guard let replace = arguments["replace"]?.stringValue else { return false }
        if replace.isEmpty { return true }
        let find = arguments["find"]?.stringValue ?? ""
        return Double(replace.count) < Double(find.count) / 4
    }

    func progressTitle(for arguments: JSONValue) -> String? {
        let title = arguments["path"]?.stringValue.map(ObsidianVault.title(of:)) ?? ""
        return String(format: String(localized: "obsidian.progress.edit %@", bundle: .module), title)
    }

    /// Everything the confirmation and the write need, resolved once.
    private struct Prepared {
        let opened: WriteTools.Opened
        let path: String
        let find: String
        let replace: String
        let summary: String
        /// The note's text now.
        let current: String
    }

    /// Resolves the call. `running` is whether the write is about to happen: a passage that isn't there exactly once
    /// then means the note changed after the user approved.
    private func prepare(_ arguments: JSONValue, _ context: ToolContext, running: Bool = false) async throws -> Prepared
    {
        guard let requested = arguments["path"]?.stringValue, !requested.isEmpty else {
            throw WriteTools.Refusal(output: .error("The path is empty."))
        }
        guard let find = arguments["find"]?.stringValue, let asked = arguments["replace"]?.stringValue else {
            throw WriteTools.Refusal(output: .error("find and replace are required."))
        }
        // A removal has no text to edit. Otherwise what the user typed replaces what the model asked for.
        let replace = asked.isEmpty ? "" : (context.userEdits?.values[WriteCards.textKey] ?? asked)
        guard !ObsidianTools.isOutsideVault(requested) else { throw NoteTarget.Failure.outsideVault }
        let opened = try await WriteTools.open(arguments, registry: registry)
        guard let path = opened.listing.links.path(matching: requested) else {
            throw WriteTools.Refusal(
                output: .error("There is no note '\(requested)' in the vault. Use a path from search_notes."))
        }
        guard VaultFiles.isNote(path) else { throw NoteTarget.Failure.notANote(path) }
        guard !VaultFiles.isHidden(path) else { throw NoteTarget.Failure.hidden }
        // An addition is not a change: it goes through add_to_note, which shows it as one and keeps what is there.
        // This judges what the model asked for, at either end of the passage. What the user typed in the editor is
        // their decision and is never refused for it.
        if asked.count > find.count, asked.hasPrefix(find) || asked.hasSuffix(find) {
            throw WriteTools.Refusal(output: .error("To add, use add_to_note."))
        }
        guard let data = await opened.vault.currentData(at: path), let note = NoteText(data) else {
            throw WriteTools.Stop.notUTF8
        }
        try Self.requireOnce(find, in: note.text, running: running)
        return Prepared(
            opened: opened, path: path, find: find, replace: replace,
            summary: WriteTools.naming(opened, in: Self.summary(path: path, find: find, replace: replace)),
            current: note.text)
    }

    /// Throws unless `find` is in `text` exactly once.
    ///
    /// While running, a passage that isn't means the note changed.
    private static func requireOnce(_ find: String, in text: String, running: Bool) throws {
        switch NoteEditor.occurrences(of: find, in: text) {
        case 1: break
        case 0: throw running ? WriteTools.Stop.changed : NoteEditError.notFound
        case let count: throw running ? WriteTools.Stop.changed : NoteEditError.multiple(count)
        }
    }

    /// The one line the user is asked to approve.
    private static func summary(path: String, find: String, replace: String) -> String {
        let title = WriteSummaries.visible(ObsidianVault.title(of: path))
        if replace.isEmpty {
            return String(
                format: String(localized: "obsidian.confirm.remove %1$@ %2$@", bundle: .module), title,
                WriteSummaries.quoted(find))
        }
        return String(
            format: String(localized: "obsidian.confirm.edit %1$@ %2$@ %3$@", bundle: .module), title,
            WriteSummaries.quoted(find), WriteSummaries.quoted(replace))
    }

    func confirmation(for arguments: JSONValue, context: ToolContext) async throws -> ToolConfirmation? {
        try await WriteTools.described {
            let prepared = try await prepare(arguments, context)
            let (find, current) = (prepared.find, prepared.current)
            let isRemoval = prepared.replace.isEmpty
            let target = NoteTarget(path: prepared.path, isNew: false, isDaily: false)
            let card = WriteCards.Card(
                summary: prepared.summary,
                title: WriteCards.word(isRemoval ? "obsidian.card.title.remove" : "obsidian.card.title.change"),
                symbol: isRemoval ? "minus.circle" : "pencil", action: isRemoval ? .remove : .change,
                readOnly: WriteCards.readOnly(note: WriteCards.noteName(target), opened: prepared.opened, heading: nil),
                textLabel: WriteCards.word("obsidian.card.field.newText"), text: isRemoval ? nil : prepared.replace)
            return WriteCards.confirmation(
                card,
                preview: { WritePreview.replacing(find, with: isRemoval ? "" : $0, in: current) })
        }
    }

    // MARK: Running

    func run(_ arguments: JSONValue, _ context: ToolContext) async throws -> ToolOutput {
        // What a write says about a note stays on the iPhone while a vault has no data policy of its own.
        await WriteTools.keepingOnDeviceIfUnregistered(
            try await perform(arguments, context), registry: registry, knowledge: knowledge)
    }

    private func perform(_ arguments: JSONValue, _ context: ToolContext) async throws -> ToolOutput {
        do {
            let prepared = try await prepare(arguments, context, running: true)
            guard WriteTools.isApproved(prepared.summary, by: context) else { throw WriteTools.Stop.changed }
            let (opened, path, find, replace) = (prepared.opened, prepared.path, prepared.find, prepared.replace)
            // Before writing: say what is wrong with the request.
            guard let before = await opened.vault.currentData(at: path), let current = NoteText(before) else {
                throw WriteTools.Stop.notUTF8
            }
            let count = NoteEditor.occurrences(of: find, in: current.text)
            if count != 1 { throw count == 0 ? NoteEditError.notFound : NoteEditError.multiple(count) }
            // The check is made again inside the coordinated write, on what the note holds then.
            try await opened.vault.write(path) { data in
                guard let note = NoteText(data) else { throw WriteTools.Stop.notUTF8 }
                do {
                    return note.encoded(try NoteEditor.replacing(find, with: replace, in: note.text))
                } catch NoteEditError.partialRemoval {
                    throw NoteEditError.partialRemoval
                } catch is NoteEditError {
                    throw WriteTools.Stop.changed
                }
            }
            try? await knowledge.reindex(sourceID: opened.vault.sourceID, path: path)
            return ToolOutput(
                forModel: .object([
                    "done": .bool(true), "note": .string(ObsidianVault.title(of: path)), "path": .string(path),
                    "removed": .bool(replace.isEmpty),
                ]))
        } catch let refusal as WriteTools.Refusal {
            return refusal.output
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return WriteTools.failure(error)
        }
    }
}
