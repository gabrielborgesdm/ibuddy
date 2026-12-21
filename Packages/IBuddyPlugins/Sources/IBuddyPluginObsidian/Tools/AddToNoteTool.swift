internal import Foundation
public import IBuddyPluginSDK

/// Adds text to a note, or makes the note.
struct AddToNoteTool: AssistantTool {
    let name = "add_to_note"
    let description =
        "Adds text to the user's Obsidian vault: at the end of a note, or at the end of one of its sections. "
        + "note is a path in the vault, a note's title, or \"daily\" for today's daily note. A note that doesn't exist "
        + "is created, and the daily note is made from the vault's daily note template. A task is a line that starts "
        + "with \"- [ ] \". Write the text exactly as it should appear in the note, in the language of the note. "
        + "The user is asked to confirm the exact text first. Use read_note first when you need to know what the note "
        + "holds."
    let parameters: JSONSchema = .object(
        properties: [
            "note": .string(description: "A note's path or title, or \"daily\" for today's daily note."),
            "text": .string(description: "The text to add, written as it should appear in the note."),
            "heading": .string(
                description:
                    "Add at the end of the section under this heading, such as \"Packing\". Missing: the end of the note."
            ),
            "vault": .string(description: "The vault's name. Only needed when more than one vault is connected."),
        ], required: ["note", "text"])
    let effect = ToolEffect.write
    // The result carries no note text, only what was done. The vault's own sources still make it as strict as them.
    let trust = OutputTrust.trusted
    let alwaysAllowable = false

    let registry: VaultRegistry
    let knowledge: any KnowledgeIndex

    // MARK: Words for the user

    func progressTitle(for arguments: JSONValue, context: ToolContext) -> String? {
        guard let target = WriteSummaries.target(arguments, registry: registry, context: context) else {
            return String(localized: "obsidian.progress.save.generic", bundle: .module)
        }
        if target.isDaily { return String(localized: "obsidian.progress.addDaily", bundle: .module) }
        let key: String.LocalizationValue =
            target.isNew ? "obsidian.progress.create %@" : "obsidian.progress.add %@"
        return String(format: String(localized: key, bundle: .module), target.title)
    }

    /// Everything the confirmation and the write need, resolved once: the vault, the note and what goes in.
    private struct Prepared {
        let opened: WriteTools.Opened
        let target: NoteTarget
        let text: String
        let heading: String?
        let template: String?
        let summary: String
        /// The note's text now, or `nil` when it doesn't exist yet.
        let current: String?
    }

    private func prepare(_ arguments: JSONValue, _ context: ToolContext) async throws -> Prepared {
        // What the user typed in the confirmation replaces what the model asked for.
        let asked = context.userEdits?.values[WriteCards.textKey] ?? arguments["text"]?.stringValue
        guard let text = asked?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { throw WriteTools.Refusal(output: .error("The text to add is empty.")) }
        let opened = try await WriteTools.open(arguments, registry: registry)
        let target = try NoteTarget.resolve(
            arguments["note"]?.stringValue ?? "", links: opened.listing.links, settings: opened.settings,
            at: WriteTools.moment(for: context))
        let template = await WriteTools.filledTemplate(
            for: target, settings: opened.settings, listing: opened.listing, vault: opened.vault, context: context)
        let heading = arguments["heading"]?.stringValue?.trimmingCharacters(in: .whitespaces)
        let summary = WriteTools.naming(
            opened,
            in: Self.summary(text: text, heading: heading, target: target, hasTemplate: template != nil))
        var current: String?
        if !target.isNew, let data = await opened.vault.currentData(at: target.path) { current = NoteText(data)?.text }
        return Prepared(
            opened: opened, target: target, text: text, heading: heading, template: template, summary: summary,
            current: current)
    }

    /// The exact words the user approves.
    ///
    /// Plain text: the quoted text is shown as it is, never parsed.
    static func summary(text: String, heading: String?, target: NoteTarget, hasTemplate: Bool) -> String {
        func bundle(_ key: String.LocalizationValue) -> String { String(localized: key, bundle: .module) }
        let quoted = WriteSummaries.quoted(text)
        let title = WriteSummaries.visible(target.title)
        if target.isDaily {
            let key: String.LocalizationValue =
                !target.isNew
                ? "obsidian.confirm.daily %@"
                : hasTemplate ? "obsidian.confirm.dailyNewTemplate %@" : "obsidian.confirm.dailyNew %@"
            return String(format: bundle(key), quoted)
        }
        if target.isNew {
            if target.folder.isEmpty {
                return String(format: bundle("obsidian.confirm.create %1$@ %2$@"), title, quoted)
            }
            return String(
                format: bundle("obsidian.confirm.createIn %1$@ %2$@ %3$@"), title,
                WriteSummaries.visible(target.folder),
                quoted)
        }
        if let heading, !heading.isEmpty {
            let name = WriteSummaries.visible(heading.trimmingCharacters(in: CharacterSet(charactersIn: "# ")))
            return String(format: bundle("obsidian.confirm.addUnder %1$@ %2$@ %3$@"), title, name, quoted)
        }
        return String(format: bundle("obsidian.confirm.add %1$@ %2$@"), title, quoted)
    }

    func confirmation(for arguments: JSONValue, context: ToolContext) async throws -> ToolConfirmation? {
        try await WriteTools.described {
            let prepared = try await prepare(arguments, context)
            let (target, heading, current) = (prepared.target, prepared.heading, prepared.current)
            let isNew = target.isNew
            let card = WriteCards.Card(
                summary: prepared.summary,
                title: WriteCards.word(isNew ? "obsidian.card.title.create" : "obsidian.card.title.add"),
                symbol: isNew ? "doc.badge.plus" : "text.badge.plus", action: isNew ? .create : .add,
                readOnly: WriteCards.readOnly(
                    note: WriteCards.noteName(target), opened: prepared.opened, heading: heading),
                textLabel: WriteCards.word(isNew ? "obsidian.card.field.text" : "obsidian.card.field.textToAdd"),
                text: prepared.text)
            return WriteCards.confirmation(
                card,
                preview: {
                    WritePreview.appending(
                        $0.trimmingCharacters(in: .whitespacesAndNewlines), to: current, under: heading)
                })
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
            let prepared = try await prepare(arguments, context)
            // What the user approved is what was resolved then: if the note or its place has changed since, stop.
            guard WriteTools.isApproved(prepared.summary, by: context) else { throw WriteTools.Stop.changed }
            let (opened, target) = (prepared.opened, prepared.target)
            try await WriteTools.add(
                prepared.text, under: prepared.heading, to: target, in: opened.vault, template: prepared.template)
            try? await knowledge.reindex(sourceID: opened.vault.sourceID, path: target.path)
            return ToolOutput(
                forModel: .object([
                    "done": .bool(true), "note": .string(target.title), "path": .string(target.path),
                    "created": .bool(target.isNew),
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

/// What the confirmations and status lines of the write tools know about the vault without waiting for it.
enum WriteSummaries {
    /// `text` with what can't be seen or can mislead made visible.
    ///
    /// Control characters, bidirectional overrides and invisible spaces show as `⟨U+202E⟩`. Line breaks and tabs stay.
    static func visible(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if isHidden(scalar) {
                result.append(contentsOf: String(format: "⟨U+%04X⟩", scalar.value).unicodeScalars)
            } else {
                result.append(scalar)
            }
        }
        return String(result)
    }

    /// Quoted text for a summary: ``visible(_:)``, Windows line endings as line breaks, and no more than two blank
    /// lines in a row (the note itself isn't changed by this).
    static func quoted(_ text: String) -> String {
        var lines: [Substring] = []
        var blanks = 0
        for line in visible(text.replacingOccurrences(of: "\r\n", with: "\n")).split(
            separator: "\n", omittingEmptySubsequences: false)
        {
            if line.allSatisfy({ $0 == " " || $0 == "\t" }) {
                blanks += 1
                if blanks > 2 { continue }
            } else {
                blanks = 0
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0A, 0x09: return false
        case 0x061C, 0x200B, 0x200E, 0x200F, 0x2028, 0x2029, 0x2060, 0xFEFF: return true
        case 0x202A...0x202E, 0x2066...0x2069: return true
        default: return scalar.properties.generalCategory == .control
        }
    }

    struct Found {
        let entry: VaultCache.Entry
        let target: NoteTarget
    }

    /// The note a call is about, from what the plugin last saw of the vault.
    static func resolved(_ arguments: JSONValue, registry: VaultRegistry, context: ToolContext) -> Found? {
        guard let entry = registry.cache.entry(named: arguments["vault"]?.stringValue),
            let note = arguments["note"]?.stringValue ?? arguments["path"]?.stringValue,
            let target = try? NoteTarget.resolve(
                note, links: entry.links, settings: entry.settings, at: WriteTools.moment(for: context))
        else { return nil }
        return Found(entry: entry, target: target)
    }

    static func target(_ arguments: JSONValue, registry: VaultRegistry, context: ToolContext) -> NoteTarget? {
        resolved(arguments, registry: registry, context: context)?.target
    }
}
