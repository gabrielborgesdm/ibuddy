internal import Foundation
internal import IBuddyCore
internal import IBuddyPluginSDK
internal import IBuddyServices

/// Running one tool call: checking it, asking the user if it has side effects, and running it.
extension Orchestrator {
    /// What a tool call needs to know about the turn it belongs to.
    struct ToolTurn {
        let context: ToolContext
        let tainted: Bool
        let sink: TurnSink
        let confirmations: any ConfirmationPresenter
        /// The ids the turn's answer cites notes and files by.
        let ledger: CitationLedger
        /// The files the user sent in the conversation, by id, so a confirmation can show a picture of one.
        var files: [UUID: InputAttachment] = [:]

        /// The context a tool sees.
        ///
        /// The files the user sent are described only to a tool that always asks: one the user may "always allow" runs
        /// without asking, so injected text could make it reach them.
        func context(for tool: any AssistantTool) -> ToolContext {
            let alwaysAsks =
                tool.effect != .read
                && !(tool.alwaysAllowable && ConfirmationPolicy.offersAlwaysAllow(for: tool.effect))
            return alwaysAsks ? context : context.withoutFiles()
        }
    }

    // MARK: One tool call

    func perform(_ call: ToolCall, offered: [CatalogTool], in turn: ToolTurn) async throws -> ToolRun {
        let sink = turn.sink
        let match = offered.first { $0.modelName == call.name }
        sink(.toolStarted(call, match?.toolID))
        if let match {
            sink(
                .toolStatus(
                    match.tool.progressTitle(for: call.arguments, context: turn.context(for: match.tool))
                        ?? ToolStatusText.using(match.manifest.name)))
        }
        guard let match else {
            let names = offered.map(\.modelName).sorted().joined(separator: ", ")
            return failure(call, nil, "There is no tool named '\(call.name)'. Available tools: \(names).")
        }
        do {
            try match.tool.parameters.validate(call.arguments)
        } catch {
            return failure(
                call, match.toolID, "Invalid arguments for '\(call.name)': \(describe(error))",
                effect: match.tool.effect)
        }
        let authorized: Authorized
        switch try await authorize(match, call, in: turn) {
        case .stop(let run): return run
        case .go(let value): authorized = value
        }
        try Task.checkCancellation()
        var output: ToolOutput
        do {
            // Only a call that was authorized carries the summary that authorized it.
            // The reader for the call's files comes with the approval, and only a tool that was asked about gets one.
            output = try await match.tool.run(
                call.arguments,
                authorized.context.approving(
                    authorized.confirmation?.summary, files: authorized.confirmation == nil ? nil : conversationFiles))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // The error's text comes from the tool, so it keeps the tool's trust and data policy like any output.
            output = .error("'\(call.name)' failed: \(describe(error))")
        }
        if output.needsApp { throw NeedsApp() }
        if authorized.isEdited, case .object(var answer) = output.forModel {
            answer["edited_by_user"] = .bool(true)
            output.forModel = .object(answer)
        }
        return await packaged(output, call, match, in: turn, didRun: true)
    }

    /// What a call runs with once it is allowed: the confirmation that authorized it and the context to run in.
    struct Authorized {
        let confirmation: ToolConfirmation?
        let context: ToolContext
        let isEdited: Bool
    }

    private enum Authorization {
        case go(Authorized)
        case stop(ToolRun)
    }

    /// Describes the action, asks the user when it must, and applies what the user edited.
    ///
    /// The user's edits reach the tool apart from the model's arguments. The tool describes the action again with
    /// them, and what it says then is what runs. An edit the tool can't describe runs nothing.
    private func authorize(_ match: CatalogTool, _ call: ToolCall, in turn: ToolTurn) async throws -> Authorization {
        let context = turn.context(for: match.tool)
        guard match.tool.effect != .read else {
            return .go(Authorized(confirmation: nil, context: context, isEdited: false))
        }
        let confirmation: ToolConfirmation
        switch await buildConfirmation(match, call, context: context) {
        case .built(let built): confirmation = await pictured(built, in: turn)
        case .needsApp: throw NeedsApp()
        case .failed(let message):
            // The message can carry text from the tool's data, so it is packaged like the tool's own output.
            return .stop(
                await packaged(
                    .error("'\(call.name)' can't be confirmed: \(message)"), call, match, in: turn, didRun: false))
        }
        switch await askIfNeeded(match, call, confirmation, tainted: turn.tainted, in: turn) {
        case .refused(let refused): return .stop(refused)
        case .approved: return .go(Authorized(confirmation: confirmation, context: context, isEdited: false))
        case .edited(let edits):
            return try await authorizeEdited(match, call, shown: confirmation, edits: edits, in: turn)
        }
    }

    /// The user edited the confirmation: the tool describes the call again with their edits.
    ///
    /// What it says then is what runs, so long as it is still the card the user was shown apart from the text they
    /// edited.
    private func authorizeEdited(
        _ match: CatalogTool, _ call: ToolCall, shown: ToolConfirmation, edits: ConfirmationEdits, in turn: ToolTurn
    ) async throws -> Authorization {
        let edited = turn.context(for: match.tool).editing(edits)
        switch await buildConfirmation(match, call, context: edited) {
        case .built(let rebuilt):
            // What the user approved must still be what runs: the edit may change the text, never the target, the
            // action or how destructive it is.
            guard
                Self.isSameApproval(
                    shown: shown, rebuilt: rebuilt, edits: edits,
                    shownIsDestructive: Self.isDestructive(match, call, shown),
                    rebuiltIsDestructive: Self.isDestructive(match, call, rebuilt))
            else {
                return .stop(
                    await packaged(
                        .error(
                            "The user edited '\(call.name)', but it no longer matches what they were shown, "
                                + "so nothing was run."),
                        call, match, in: turn, didRun: false))
            }
            return .go(Authorized(confirmation: await pictured(rebuilt, in: turn), context: edited, isEdited: true))
        case .needsApp: throw NeedsApp()
        case .failed(let message):
            return .stop(
                await packaged(
                    .error("The user edited '\(call.name)', but the edited version can't be used: \(message)"),
                    call, match, in: turn, didRun: false))
        }
    }

    /// The confirmation with a small picture on each of its files that is a photo the user sent: IBuddy makes the
    /// picture from the copy it keeps, so the tool never reads the file to show it.
    private func pictured(_ confirmation: ToolConfirmation, in turn: ToolTurn) async -> ToolConfirmation {
        guard let store = attachments, let form = confirmation.details?.form, !turn.files.isEmpty else {
            return confirmation
        }
        var thumbnails: [String: Data] = [:]
        for file in form.files {
            guard let id = UUID(uuidString: file.id), let attachment = turn.files[id], attachment.kind == .image,
                let data = await ThumbnailEncoder.jpeg(of: attachment, in: store)
            else { continue }
            thumbnails[file.id] = data
        }
        guard !thumbnails.isEmpty, let details = confirmation.details else { return confirmation }
        var result = confirmation
        result.details = details.settingThumbnails(thumbnails)
        return result
    }

    /// Whether `rebuilt`, the confirmation made again with the user's edits, is the one `shown` to them, apart from
    /// the text they edited: the same heading, action and symbol, as destructive as before, the same read-only lines
    /// (the note, the vault, the section) and the same files, less those the user removed.
    static func isSameApproval(
        shown: ToolConfirmation, rebuilt: ToolConfirmation, edits: ConfirmationEdits, shownIsDestructive: Bool,
        rebuiltIsDestructive: Bool
    ) -> Bool {
        guard shown.title == rebuilt.title, shown.action == rebuilt.action, shown.symbol == rebuilt.symbol,
            shownIsDestructive == rebuiltIsDestructive
        else { return false }
        let (before, after) = (shown.details?.form, rebuilt.details?.form)
        guard before?.readOnly == after?.readOnly else { return false }
        let kept = Set((before?.files ?? []).map(\.id)).subtracting(edits.removedFiles)
        let added = Set(edits.addedFiles.map { $0.id.uuidString })
        return kept == Set((after?.files ?? []).map(\.id)).subtracting(added)
    }

    /// Whether the call deletes something: the tool says so for its arguments, or the confirmation's action is
    /// "Remove".
    static func isDestructive(_ match: CatalogTool, _ call: ToolCall, _ confirmation: ToolConfirmation) -> Bool {
        match.tool.isDestructive(for: call.arguments) || confirmation.action == .delete
            || confirmation.action == .remove
    }

    /// The turn must continue in the app: the confirmation is too long for where the turn runs.
    struct NeedsApp: Error {}

    /// A tool's result as a record: the policy it carries, and its text wrapped as data when it is untrusted.
    private func packaged(
        _ output: ToolOutput, _ call: ToolCall, _ match: CatalogTool, in turn: ToolTurn, didRun: Bool
    ) async -> ToolRun {
        // A plugin's results are as strict as the strictest source it owns, even when the tool read files directly.
        let owned = await ownedSources?.ownedSources(of: match.toolID.pluginID) ?? []
        let policy = output.effectivePolicy(
            tool: match.toolID, declaredTrust: match.tool.trust, pluginPolicy: match.manifest.dataPolicy,
            ownedSources: owned.map {
                PolicyInput(source: "source:\($0.id)", trust: $0.trust, cloudAllowed: $0.dataPolicy.cloudAllowed)
            })
        var content = Self.json(output.forModel)
        let issued = turn.ledger.issue(output.citations, pluginID: match.toolID.pluginID, in: content)
        content = issued.text
        for citation in issued.new { turn.sink(.noteCitation(citation)) }
        if let reason = output.wordsOnlyReason { turn.sink(.searchedByWordsOnly(reason)) }
        let images = await Self.prepared(output.images)
        var withoutImages: String?
        if policy.trust == .untrusted {
            // The notes that stand in for an image (its name, context and OCR text) are untrusted too, so a model that
            // can't see the image reads them inside the same wrapper, defused the same way.
            if !images.isEmpty {
                withoutImages = UntrustedContentWrapper.wrap(
                    content + "\n" + images.map(\.note).joined(separator: "\n"), source: match.toolID.rawValue)
            }
            content = UntrustedContentWrapper.wrap(content, source: match.toolID.rawValue)
        }
        return ToolRun(
            call: call, toolID: match.toolID,
            result: ToolResultPayload(
                callID: call.id, name: call.name, content: content, isError: output.isError, images: images,
                contentWithoutImages: withoutImages),
            attachments: output.attachments.map { Self.rewriting($0, ids: issued.ids) }, actions: output.actions,
            policy: policy, needsForegroundPermission: output.needsForegroundPermission, effect: match.tool.effect,
            didRun: didRun)
    }

    private enum Built {
        case built(ToolConfirmation)
        case needsApp
        case failed(String)
    }

    /// How long a tool has to describe what it is about to do.
    private static let confirmationLimit = Duration.seconds(15)

    /// Builds the confirmation.
    ///
    /// A throw, a `nil` or a timeout ends the call without asking.
    private func buildConfirmation(_ match: CatalogTool, _ call: ToolCall, context: ToolContext) async -> Built {
        let tool = match.tool
        let arguments = call.arguments
        return await withTaskGroup(of: Built.self) { group in
            group.addTask {
                do {
                    guard let confirmation = try await tool.confirmation(for: arguments, context: context) else {
                        return .failed("the tool could not describe the action")
                    }
                    return .built(confirmation)
                } catch ToolConfirmationError.needsApp {
                    return .needsApp
                } catch is CancellationError {
                    return .failed("cancelled")
                } catch {
                    return .failed(error.localizedDescription)
                }
            }
            group.addTask {
                try? await Task.sleep(for: Self.confirmationLimit)
                return .failed("it took too long")
            }
            let first = await group.next() ?? .failed("cancelled")
            group.cancelAll()
            return first
        }
    }

    /// What the user answered, as the call goes on.
    private enum Asked {
        case approved
        case edited(ConfirmationEdits)
        case refused(ToolRun)
    }

    /// Asks the user when the tool needs it, and returns the failure to report when they don't approve.
    private func askIfNeeded(
        _ match: CatalogTool, _ call: ToolCall, _ confirmation: ToolConfirmation, tainted: Bool, in turn: ToolTurn
    ) async -> Asked {
        let effect = match.tool.effect
        // A tool that is never always-allowed asks every time, whatever was stored for it.
        let allowable = match.tool.alwaysAllowable
        let remembered =
            allowable && ConfirmationPolicy.offersAlwaysAllow(for: effect) && alwaysAllow.isAlwaysAllowed(match.toolID)
        guard ConfirmationPolicy.mustConfirm(effect: effect, alwaysAllowed: remembered, turnTainted: tainted) else {
            return .approved
        }
        let reason: ConfirmationReason? = tainted ? .untrustedContent : nil
        let destructive = Self.isDestructive(match, call, confirmation)
        switch await confirm(match, confirmation, reason: reason, isDestructive: destructive, in: turn) {
        case .approve(let always):
            if always, allowable, ConfirmationPolicy.offersAlwaysAllow(for: effect) {
                alwaysAllow.allowAlways(match.toolID)
            }
            return .approved
        case .approveEdited(let edits, let always):
            if always, allowable, ConfirmationPolicy.offersAlwaysAllow(for: effect) {
                alwaysAllow.allowAlways(match.toolID)
            }
            // A confirmation without a form has nothing to edit.
            return confirmation.details?.form == nil ? .approved : .edited(edits)
        case .deny:
            return .refused(
                failure(call, match.toolID, "The user declined to run '\(call.name)'.", declined: true, effect: effect))
        case .dismissed:
            return .refused(
                failure(call, match.toolID, "The user did not answer, so '\(call.name)' was not run.", effect: effect))
        }
    }

    private func confirm(
        _ match: CatalogTool, _ confirmation: ToolConfirmation, reason: ConfirmationReason?,
        isDestructive: Bool = false, in turn: ToolTurn
    ) async -> ConfirmationAnswer {
        let (sink, presenter) = (turn.sink, turn.confirmations)
        let request = ConfirmationRequest(
            toolID: match.toolID, summary: confirmation.summary,
            allowsAlwaysAllow: match.tool.alwaysAllowable
                && ConfirmationPolicy.offersAlwaysAllow(for: match.tool.effect),
            reason: reason,
            isDestructive: isDestructive || match.tool.effect == .destructive || confirmation.action == .delete
                || confirmation.action == .remove,
            title: confirmation.title,
            symbol: confirmation.symbol, action: confirmation.action, details: confirmation.details)
        sink(.confirmationNeeded(request))
        // Waiting for the user doesn't count toward the turn's deadline.
        return await TurnTimeBudget.paused { await presenter.confirm(request) }
    }

    /// `attachment` with the keys of its links turned into the ids the turn issued.
    static func rewriting(_ attachment: IBuddyPluginSDK.Attachment, ids: [String: String]) -> IBuddyPluginSDK.Attachment
    {
        guard !ids.isEmpty else { return attachment }
        return IBuddyPluginSDK.Attachment(
            id: attachment.id, kind: attachment.kind, title: attachment.title, summary: attachment.summary,
            payload: CitationLedger.rewrite(attachment.payload, ids: ids))
    }

    /// The images of a tool's output, ready to send: no larger than an attached photo, without metadata.
    ///
    /// An image that can't be read is left out, and its name and text are kept in the result's text by the
    /// tool.
    ///
    /// Decoding and encoding take a while, so this runs off the Orchestrator's actor.
    @concurrent
    static func prepared(_ images: [ToolImage]) async -> [ToolResultImage] {
        let preparer = ImagePreparer()
        return images.compactMap { image in
            guard let prepared = try? preparer.prepare(image.data) else { return nil }
            let name = (image.name as NSString).deletingPathExtension + "." + prepared.fileExtension
            return ToolResultImage(
                image: ImageInput(filename: name, mediaType: prepared.mediaType, data: prepared.data),
                context: image.context, text: image.text)
        }
    }

    func failure(
        _ call: ToolCall, _ toolID: ToolID?, _ message: String, declined: Bool = false, effect: ToolEffect? = nil
    ) -> ToolRun {
        ToolRun(
            call: call, toolID: toolID,
            result: ToolResultPayload(
                callID: call.id, name: call.name, content: Self.json(.object(["error": .string(message)])),
                isError: true),
            attachments: [], actions: [], policy: .initial, wasDeclined: declined, effect: effect)
    }

    func describe(_ error: any Error) -> String {
        (error as? JSONSchemaError)?.description ?? error.localizedDescription
    }

    static func json(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "null"
    }
}
