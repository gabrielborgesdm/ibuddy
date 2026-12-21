internal import Foundation
public import IBuddyPluginSDK
internal import UniformTypeIdentifiers

/// Saves a photo or file the user sent in this conversation into the vault, and shows it in a note.
struct SaveToVaultTool: AssistantTool {
    let name = "save_to_vault"
    let description =
        "Saves a photo or file the user sent in this conversation into their Obsidian vault, as the original with its "
        + "full resolution, in the vault's attachment folder, and embeds it in a note. attachment is the id given with "
        + "the file in the conversation (\"Attachment id …\"), or its name. note is a path in the vault, a note's "
        + "title, or \"daily\". text is optional: written in the note with the embed, so \"create a note with this "
        + "text and this photo\" is one call. The user is asked to confirm first."
    let parameters: JSONSchema = .object(
        properties: [
            "attachment": .string(
                description: "The id of the file, as given with it in the conversation, or its name."),
            "note": .string(description: "The note that shows it: a path or title, or \"daily\"."),
            "text": .string(description: "Text to write in the note with the file. Optional."),
            "heading": .string(description: "Embed it at the end of the section under this heading."),
            "vault": .string(description: "The vault's name. Only needed when more than one vault is connected."),
        ], required: ["attachment", "note"])
    let effect = ToolEffect.write
    let trust = OutputTrust.trusted
    let alwaysAllowable = false
    let usesAttachments = true

    let registry: VaultRegistry
    let knowledge: any KnowledgeIndex

    // MARK: Words for the user

    func progressTitle(for _: JSONValue) -> String? {
        String(localized: "obsidian.progress.save.generic", bundle: .module)
    }

    func progressTitle(for arguments: JSONValue, context: ToolContext) -> String? {
        guard let file = try? Self.file(arguments, in: context) else { return progressTitle(for: arguments) }
        return String(format: String(localized: "obsidian.progress.save %@", bundle: .module), file.name)
    }

    /// Everything the confirmation and the write need, resolved once.
    private struct Prepared {
        let opened: WriteTools.Opened
        let target: NoteTarget
        let file: ConversationFile
        /// The text written with the file, or `nil`.
        let text: String?
        let summary: String
        /// The note's text now, or `nil` when it doesn't exist yet.
        let current: String?
        /// The line that embeds the file, as the note will have it.
        let embed: String
    }

    private func prepare(_ arguments: JSONValue, _ context: ToolContext) async throws -> Prepared {
        let file = try Self.file(arguments, in: context)
        let opened = try await WriteTools.open(arguments, registry: registry)
        let target = try NoteTarget.resolve(
            arguments["note"]?.stringValue ?? "", links: opened.listing.links, settings: opened.settings,
            at: WriteTools.moment(for: context))
        // What the user typed in the confirmation replaces what the model asked for.
        let asked = context.userEdits?.values[WriteCards.textKey] ?? arguments["text"]?.stringValue
        let text = asked?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        var summary = Self.summary(of: file, target: target)
        if let text {
            summary +=
                "\n" + String(format: WriteCards.word("obsidian.confirm.saveText %@"), WriteSummaries.quoted(text))
        }
        var current: String?
        if !target.isNew, let data = await opened.vault.currentData(at: target.path) { current = NoteText(data)?.text }
        // The name the file will have, as far as it is known before the bytes are read.
        let (base, ext) = Self.nameParts(of: file, data: nil)
        let folder = opened.settings.attachmentFolder(forNoteAt: target.path)
        let fileName = (try? await opened.vault.uniqueName(in: folder, base: base, extension: ext)) ?? base + "." + ext
        let embed = Self.embed(
            fileName, at: (folder.isEmpty ? "" : folder + "/") + fileName, settings: opened.settings,
            others: opened.listing.links.paths)
        return Prepared(
            opened: opened, target: target, file: file, text: text,
            summary: WriteTools.naming(opened, in: summary), current: current, embed: embed)
    }

    static func summary(of file: ConversationFile, target: NoteTarget) -> String {
        let isPhoto = UTType(file.typeIdentifier)?.conforms(to: .image) ?? false
        func word(_ key: String.LocalizationValue) -> String { String(localized: key, bundle: .module) }
        var details = ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file)
        if file.includesLocation { details += ", " + word("obsidian.confirm.includesLocation") }
        let note = WriteSummaries.visible(target.title)
        let name = WriteSummaries.visible(file.name)
        if file.isOriginal {
            let kind = word(isPhoto ? "obsidian.confirm.kind.original.photo" : "obsidian.confirm.kind.original.file")
            return String(format: word("obsidian.confirm.save %1$@ %2$@ %3$@ %4$@"), kind, name, details, note)
        }
        let kind = word(isPhoto ? "obsidian.confirm.kind.photo" : "obsidian.confirm.kind.file")
        return String(format: word("obsidian.confirm.saveOlder %1$@ %2$@ %3$@ %4$@"), kind, name, details, note)
    }

    func confirmation(for arguments: JSONValue, context: ToolContext) async throws -> ToolConfirmation? {
        try await WriteTools.described {
            let prepared = try await prepare(arguments, context)
            let (target, current, embed, file) = (prepared.target, prepared.current, prepared.embed, prepared.file)
            let heading = arguments["heading"]?.stringValue?.trimmingCharacters(in: .whitespaces)
            let row = ConfirmationForm.File(
                id: file.id.uuidString, name: WriteSummaries.visible(file.name), size: file.size, isRemovable: false,
                detail: file.includesLocation ? WriteCards.word("obsidian.card.includesLocation") : nil)
            let card = WriteCards.Card(
                summary: prepared.summary, title: WriteCards.word("obsidian.card.title.save"),
                symbol: "square.and.arrow.down", action: .save,
                readOnly: WriteCards.readOnly(
                    note: WriteCards.noteName(target), opened: prepared.opened, heading: heading),
                textLabel: WriteCards.word("obsidian.card.field.text"), text: prepared.text, textIsRequired: false,
                files: [row])
            return WriteCards.confirmation(
                card,
                preview: {
                    WritePreview.appending(Self.addition($0, embed: embed), to: current, under: heading)
                })
        }
    }

    /// What goes in the note: the text, then the embed.
    static func addition(_ text: String?, embed: String) -> String {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return embed }
        return text + "\n\n" + embed
    }

    /// The file a call names: by the short id shown with it, by its UUID, or by its name (the newest wins).
    ///
    /// Only the conversation's own files are there to name. With one file in the conversation, a call that names none
    /// of them by an id means that one.
    static func file(_ arguments: JSONValue, in context: ToolContext) throws -> ConversationFile {
        let available = context.conversationFiles
        guard !available.isEmpty else {
            throw WriteTools.Refusal(
                output: .error(
                    "This chat has no files. Ask the user to send the file in the chat first. Nothing was saved."))
        }
        let wanted = arguments["attachment"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let byID = available.first(where: {
            $0.shortID == wanted.lowercased() || $0.id.uuidString.caseInsensitiveCompare(wanted) == .orderedSame
        }) {
            return byID
        }
        if let byName = available.first(where: { $0.name.caseInsensitiveCompare(wanted) == .orderedSame })
            ?? available.first(where: {
                ($0.name as NSString).deletingPathExtension.caseInsensitiveCompare(wanted) == .orderedSame
            })
        {
            return byName
        }
        // Something that is shaped like an id of a file that isn't here is never mapped to the one that is.
        let looksLikeID = wanted.count >= 8 && wanted.allSatisfy { $0.isHexDigit || $0 == "-" }
        if available.count == 1, !looksLikeID { return available[0] }
        let list = available.map { "\($0.shortID) (\(WriteSummaries.visible($0.name)))" }.joined(separator: ", ")
        throw WriteTools.Refusal(
            output: .error(
                "There is no file '\(WriteSummaries.visible(wanted))' in this conversation. Files: \(list). Nothing was saved."
            ))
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
            guard WriteTools.isApproved(prepared.summary, by: context) else { throw WriteTools.Stop.changed }
            let (opened, target, file) = (prepared.opened, prepared.target, prepared.file)
            // Only now, after the user approved, are the original's bytes read, and only through the reader an
            // approved call has: it reads this conversation's files, and only the ones this call was shown.
            let contents: ConversationFileContents
            do {
                guard let reader = context.fileReader else { throw ConversationFileError.notInConversation }
                contents = try await reader.file(file.id, version: .original)
            } catch ConversationFileError.unavailable {
                throw WriteTools.Refusal(
                    output: .error(
                        "\(file.name) can't be read while the iPhone is locked; try again after unlocking. "
                            + "Nothing was saved."))
            } catch ConversationFileError.missing {
                throw WriteTools.Refusal(output: .error("\(file.name) was deleted. Nothing was saved."))
            } catch {
                throw WriteTools.Refusal(
                    output: .error("\(file.name) isn't a file in this conversation. Nothing was saved."))
            }
            let (base, ext) = Self.nameParts(of: file, data: contents.data)
            let folder = opened.settings.attachmentFolder(forNoteAt: target.path)
            let fileName = try await opened.vault.uniqueName(in: folder, base: base, extension: ext)
            let filePath = (folder.isEmpty ? "" : folder + "/") + fileName
            try await opened.vault.create(filePath, data: contents.data)
            let embed = Self.embed(
                fileName, at: filePath, settings: opened.settings, others: opened.listing.links.paths)
            let template = await WriteTools.filledTemplate(
                for: target, settings: opened.settings, listing: opened.listing, vault: opened.vault, context: context)
            try await WriteTools.add(
                Self.addition(prepared.text, embed: embed), under: arguments["heading"]?.stringValue, to: target,
                in: opened.vault, template: template)
            try? await knowledge.reindex(sourceID: opened.vault.sourceID, path: filePath)
            try? await knowledge.reindex(sourceID: opened.vault.sourceID, path: target.path)
            return ToolOutput(
                forModel: .object([
                    "done": .bool(true), "file": .string(filePath), "note": .string(target.title),
                    "path": .string(target.path), "original": .bool(file.isOriginal),
                ]))
        } catch let refusal as WriteTools.Refusal {
            return refusal.output
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return WriteTools.failure(error)
        }
    }

    /// The name and extension the file is saved under.
    ///
    /// The preview has no bytes, but the platform sniffed the original's first bytes when it listed the file
    /// (``ConversationFile/originalTypeIdentifier``); the run has the bytes. Both give the same extension for the
    /// same file, so the name a confirmation shows is the name written.
    ///
    /// The file's own extension is kept, except when it has none ("Photo 1") or the file is a prepared copy kept for an
    /// older message, whose format is the prepared image's, not the name's.
    static func nameParts(of file: ConversationFile, data: Data?) -> (base: String, ext: String) {
        let cleaned = NoteTarget.cleanedName((file.name as NSString).lastPathComponent)
        var base = (cleaned as NSString).deletingPathExtension
        var ext = (cleaned as NSString).pathExtension
        if base.isEmpty { base = "attachment" }
        // Without an extension Obsidian takes the embed for a link to a note that doesn't exist.
        let sniffed =
            data.flatMap(FileTypeSniffer.fileExtension(of:))
            ?? file.originalTypeIdentifier.flatMap(FileTypeSniffer.fileExtension(forTypeIdentifier:))
        if let sniffed {
            if ext.isEmpty || (!file.isOriginal && UTType(filenameExtension: ext) != UTType(filenameExtension: sniffed))
            {
                ext = sniffed
            }
        } else if ext.isEmpty || (!file.isOriginal && UTType(file.typeIdentifier)?.conforms(to: .image) == true) {
            ext = UTType(file.typeIdentifier)?.preferredFilenameExtension ?? "bin"
        }
        return (base, ext)
    }

    /// The line that shows the file in a note, written the way the vault writes links.
    static func embed(_ name: String, at path: String, settings: VaultSettings, others: [String]) -> String {
        if settings.usesMarkdownLinks {
            let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
            return "![](\(encoded))"
        }
        let clash = others.contains {
            $0 != path && ($0 as NSString).lastPathComponent.lowercased() == name.lowercased()
        }
        return "![[\(settings.linkFormat == "shortest" && !clash ? name : path)]]"
    }
}

extension String {
    fileprivate var nilIfEmpty: String? { isEmpty ? nil : self }
}
