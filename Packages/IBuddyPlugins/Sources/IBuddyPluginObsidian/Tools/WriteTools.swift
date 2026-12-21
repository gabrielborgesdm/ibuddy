internal import Foundation
public import IBuddyPluginSDK

/// What the three write tools do the same way.
enum WriteTools {
    /// Why a write stopped, for the model.
    enum Stop: Error, Equatable {
        case notUTF8
        /// The text the user approved is no longer in the note.
        case changed
    }

    static let changedMessage = "The note changed in Obsidian. Nothing was written."

    /// The model-facing result for a failure of a write.
    static func failure(_ error: any Error) -> ToolOutput {
        switch error {
        case let error as NoteTarget.Failure: return failure(error)
        case let error as NoteEditError: return failure(error)
        case let error as Stop: return failure(error)
        case is VaultError:
            return .error("The note isn't saved as UTF-8 text, so it was left alone.")
        case let error as FileAccessError: return failure(error)
        default:
            return .error("Couldn't write to the vault: \(error.localizedDescription)")
        }
    }

    private static func failure(_ error: NoteTarget.Failure) -> ToolOutput {
        switch error {
        case .empty: .error("The note is empty. Name a note, its path, or \"daily\".")
        case .outsideVault:
            .error("A path must be inside the vault and written without '..' or a leading '/'.")
        case .hidden: .error("Hidden folders such as .obsidian and .trash are never written.")
        case .notANote(let found): .error("\(found) isn't a note. Only Markdown notes can be written to.")
        case .noName: .error("The note's name is empty.")
        }
    }

    private static func failure(_ error: NoteEditError) -> ToolOutput {
        switch error {
        case .empty: .error("`find` is empty. Quote the text to change.")
        case .notFound: .error("That text isn't in the note.")
        case .multiple(let count): .error("That text is in the note \(count) times. Quote more of it.")
        case .partialRemoval:
            .error("To remove text, quote the whole line. To change part of a line, give the new text.")
        }
    }

    private static func failure(_ error: Stop) -> ToolOutput {
        switch error {
        case .notUTF8: .error("The note isn't saved as UTF-8 text, so it was left alone.")
        case .changed: .error(changedMessage)
        }
    }

    private static func failure(_ error: FileAccessError) -> ToolOutput {
        switch error {
        case .outsideFolder:
            .error("A path must be inside the vault and written without '..' or a leading '/'.")
        case .accessLost, .notGranted:
            .error("The vault can't be opened right now.", actions: [.openSources])
        case .inCloud(let name):
            .error("\(name) is still in iCloud. It is being downloaded; try again in a moment.")
        case .hidden: .error("Hidden folders such as .obsidian and .trash are never written.")
        case .missing(let name): .error("\(name) isn't in the vault.")
        case .exists(let name): .error("\(name) already exists, so nothing was written.")
        }
    }

    /// `output`, marked as not for the cloud while a connected vault isn't registered with the retrieval service.
    ///
    /// Such a vault has no switch for the cloud yet, so what a write says about its notes (a result or an error) stays
    /// on this iPhone, as `read_note` and `search_notes` do. Every connected vault counts, as a call that names none
    /// may still have been about the unregistered one.
    static func keepingOnDeviceIfUnregistered(
        _ output: ToolOutput, registry: VaultRegistry, knowledge: any KnowledgeIndex
    ) async -> ToolOutput {
        var output = output
        if await ObsidianTools.unregistered(await registry.all(), in: knowledge) { output.cloudAllowed = false }
        return output
    }

    /// A result to give the model instead of writing.
    ///
    /// As an error it reads as the message the model is given.
    struct Refusal: LocalizedError {
        let output: ToolOutput

        var errorDescription: String? { output.forModel.objectValue?["error"]?.stringValue }
    }

    /// Runs `work`; whatever it throws reaches the model as a message it can read, never as a generic failure.
    static func described<Result: Sendable>(_ work: () async throws -> Result) async throws -> Result {
        do {
            return try await work()
        } catch let refusal as Refusal {
            throw refusal
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Refusal(output: failure(error))
        }
    }

    /// A vault, scanned just now, and what it says about itself.
    struct Opened {
        let vault: ObsidianVault
        let listing: ObsidianVault.Listing
        let settings: VaultSettings
        /// How many vaults are connected: more than one, and the confirmation names the vault.
        let connectedCount: Int
    }

    /// The vault a call is about, scanned just now so notes made elsewhere are seen.
    ///
    /// A vault name that matches none is refused, never mapped to another vault.
    static func open(_ arguments: JSONValue, registry: VaultRegistry) async throws -> Opened {
        let vaults = await registry.all()
        guard !vaults.isEmpty else { throw Refusal(output: ObsidianTools.noVault()) }
        let name = arguments["vault"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let list = vaults.map(\.name).joined(separator: ", ")
        // With several vaults a write names one: a missing name isn't guessed.
        if vaults.count > 1, name.isEmpty {
            throw Refusal(output: .error("Say which vault. The connected vaults: \(list)."))
        }
        guard let vault = ObsidianTools.vault(named: name, in: vaults) else {
            throw Refusal(output: .error("There is no vault named \(name). The connected vaults: \(list)."))
        }
        do {
            let listing = try await vault.scan()
            return Opened(
                vault: vault, listing: listing, settings: await vault.settings(), connectedCount: vaults.count)
        } catch {
            throw Refusal(output: failure(error))
        }
    }

    /// The confirmation `summary` with the vault's name, when more than one vault is connected.
    static func naming(_ opened: Opened, in summary: String) -> String {
        guard opened.connectedCount > 1 else { return summary }
        return summary
            + String(
                format: String(localized: "obsidian.confirm.vault %@", bundle: .module),
                WriteSummaries.visible(opened.vault.name))
    }

    /// What `run` checks before it writes: the summary it builds now is the one the user approved.
    static func isApproved(_ summary: String, by context: ToolContext) -> Bool {
        context.approvedSummary == summary
    }

    /// The context's date, calendar and locale, as a note is named.
    static func moment(for context: ToolContext) -> NoteTarget.Moment {
        NoteTarget.Moment(date: context.date, calendar: calendar(for: context), locale: context.locale)
    }

    static func calendar(for context: ToolContext) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = context.timeZone
        return calendar
    }

    /// Adds `text` to a note: the note's own text with the addition, written the way the note was.
    ///
    /// A note that doesn't exist is made (from the daily template when it is the daily note).
    ///
    /// The note is read again inside the coordinated write, so whatever changed it meanwhile is kept.
    static func add(
        _ text: String, under heading: String?, to target: NoteTarget, in vault: ObsidianVault,
        template: String?
    ) async throws {
        try await vault.write(target.path) { data in
            guard let note = NoteText(data) else { throw Stop.notUTF8 }
            var base = note.text
            if data == nil, let template { base = template }
            // Text goes in with the accents the note uses.
            let decomposed = base != base.precomposedStringWithCanonicalMapping
            let addition = decomposed ? text.decomposedStringWithCanonicalMapping : text
            return note.encoded(NoteEditor.appending(addition, to: base, under: heading))
        }
    }

    /// The daily note's template, filled in, or `nil` when there is none to use.
    static func filledTemplate(
        for target: NoteTarget, settings: VaultSettings, listing: ObsidianVault.Listing, vault: ObsidianVault,
        context: ToolContext
    ) async -> String? {
        guard target.isDaily, target.isNew, let templatePath = settings.dailyNotesTemplatePath,
            let found = listing.links.path(matching: templatePath), VaultFiles.isNote(found),
            let data = await vault.currentData(at: found), let template = NoteText(data)
        else { return nil }
        return NoteTemplate.fill(
            template.text, title: target.title, dateFormat: settings.dailyNotesFormat, at: moment(for: context))
    }
}
