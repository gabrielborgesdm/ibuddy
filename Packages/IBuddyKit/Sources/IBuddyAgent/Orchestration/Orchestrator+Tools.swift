internal import Foundation
internal import IBuddyCore
internal import IBuddyPluginSDK

/// Running one tool call: checking it, asking the user if it has side effects, and running it.
extension Orchestrator {
    /// What a tool call needs to know about the turn it belongs to.
    struct ToolTurn {
        let context: ToolContext
        let tainted: Bool
        let sink: TurnSink
        let confirmations: any ConfirmationPresenter
    }

    // MARK: One tool call

    func perform(_ call: ToolCall, offered: [CatalogTool], in turn: ToolTurn) async throws -> ToolRun {
        let (context, tainted, sink) = (turn.context, turn.tainted, turn.sink)
        let match = offered.first { $0.modelName == call.name }
        sink(.toolStarted(call, match?.toolID))
        if let match {
            sink(.toolStatus(match.tool.progressTitle ?? ToolStatusText.using(match.manifest.name)))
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
        if let refused = await askIfNeeded(match, call, tainted: tainted, in: turn) { return refused }
        try Task.checkCancellation()
        let output: ToolOutput
        do {
            output = try await match.tool.run(call.arguments, context)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // The error's text comes from the tool, so it keeps the tool's trust and data policy like any output.
            output = .error("'\(call.name)' failed: \(describe(error))")
        }
        let policy = output.effectivePolicy(
            tool: match.toolID, declaredTrust: match.tool.trust, pluginPolicy: match.manifest.dataPolicy)
        var content = Self.json(output.forModel)
        if policy.trust == .untrusted {
            content = UntrustedContentWrapper.wrap(content, source: match.toolID.rawValue)
        }
        return ToolRun(
            call: call, toolID: match.toolID,
            result: ToolResultPayload(callID: call.id, name: call.name, content: content, isError: output.isError),
            attachments: output.attachments, actions: output.actions, policy: policy,
            needsForegroundPermission: output.needsForegroundPermission, effect: match.tool.effect,
            didRun: true)
    }

    /// Asks the user when the tool needs it, and returns the failure to report when they don't approve.
    private func askIfNeeded(
        _ match: CatalogTool, _ call: ToolCall, tainted: Bool, in turn: ToolTurn
    ) async -> ToolRun? {
        let effect = match.tool.effect
        let remembered = ConfirmationPolicy.offersAlwaysAllow(for: effect) && alwaysAllow.isAlwaysAllowed(match.toolID)
        guard ConfirmationPolicy.mustConfirm(effect: effect, alwaysAllowed: remembered, turnTainted: tainted) else {
            return nil
        }
        let reason: ConfirmationReason? = tainted && remembered ? .untrustedContent : nil
        switch await confirm(match, call, reason: reason, in: turn) {
        case .approve(let always):
            if always, ConfirmationPolicy.offersAlwaysAllow(for: effect) { alwaysAllow.allowAlways(match.toolID) }
            return nil
        case .deny:
            return failure(
                call, match.toolID, "The user declined to run '\(call.name)'.", declined: true, effect: effect)
        case .dismissed:
            return failure(
                call, match.toolID, "The user did not answer, so '\(call.name)' was not run.", effect: effect)
        }
    }

    func confirm(
        _ match: CatalogTool, _ call: ToolCall, reason: ConfirmationReason? = nil, in turn: ToolTurn
    ) async -> ConfirmationAnswer {
        let (context, sink, presenter) = (turn.context, turn.sink, turn.confirmations)
        let summary =
            match.tool.confirmationSummary(for: call.arguments, context: context)
            ?? "Run \(call.name) with \(Self.json(call.arguments))"
        let request = ConfirmationRequest(
            toolID: match.toolID, summary: summary,
            allowsAlwaysAllow: ConfirmationPolicy.offersAlwaysAllow(for: match.tool.effect), reason: reason,
            isDestructive: match.tool.effect == .destructive)
        sink(.confirmationNeeded(request))
        // Waiting for the user doesn't count toward the turn's deadline.
        return await TurnTimeBudget.paused { await presenter.confirm(request) }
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
