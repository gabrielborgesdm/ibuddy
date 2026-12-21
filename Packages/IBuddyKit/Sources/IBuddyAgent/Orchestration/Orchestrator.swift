internal import Foundation
public import IBuddyCore
public import IBuddyPluginSDK
public import IBuddyServices
internal import Synchronization

/// Runs a turn: asks the model, runs the tools it requests, and feeds the results back until it answers.
///
/// Turns in different conversations run at the same time. The orchestrator suspends at every `await`, so
/// one turn waiting on a model never holds up another.
public actor Orchestrator {
    let catalog: PluginCatalog
    let providers: [any LLMProvider]
    let routing: @Sendable () -> RoutingConfiguration
    let confirmations: any ConfirmationPresenter
    let alwaysAllow: any AlwaysAllowStore
    let clock: any Clock<Duration>
    let context: ContextAssembler
    let router: any ToolRouter
    let attachments: (any AttachmentStore)?
    let ownedSources: (any OwnedSourceProviding)?
    let conversationFiles: (any ConversationFileReading)?

    /// Creates an orchestrator.
    ///
    /// - Parameters:
    ///   - catalog: The plugins whose tools the model may use.
    ///   - providers: The models that may serve a turn, in the order of the user's Settings.
    ///   - confirmations: Asks the user before a tool with side effects runs.
    ///   - alwaysAllow: The write tools the user chose to always allow.
    ///   - routing: The user's routing settings. Read again at the start of each turn.
    ///   - clock: Measures turn deadlines. Tests pass a fake one.
    ///   - context: Builds the system message of every request. By default it has the date, time, time zone
    ///     and locale, and what enabled plugins add.
    ///   - router: Chooses which tools are offered for each turn, and whether the model must call one first.
    ///   - attachments: Where the files of a message's attachments are read from. Without it, attachments
    ///     reach the model as "no longer available".
    ///   - ownedSources: The knowledge sources each plugin owns. A plugin's tool results are as strict as the
    ///     strictest of them.
    ///   - conversationFiles: Reads the files the user sent. Only a call the user approved gets a reader, bound to its
    ///     own conversation and to the files it was shown.
    public init(
        catalog: PluginCatalog, providers: [any LLMProvider], confirmations: any ConfirmationPresenter,
        alwaysAllow: any AlwaysAllowStore = NoAlwaysAllow(),
        routing: @escaping @Sendable () -> RoutingConfiguration = { RoutingConfiguration() },
        clock: any Clock<Duration> = ContinuousClock(), context: ContextAssembler? = nil,
        router: any ToolRouter, attachments: (any AttachmentStore)? = nil,
        ownedSources: (any OwnedSourceProviding)? = nil, conversationFiles: (any ConversationFileReading)? = nil
    ) {
        self.conversationFiles = conversationFiles
        self.attachments = attachments
        self.ownedSources = ownedSources
        self.catalog = catalog
        self.providers = providers
        self.routing = routing
        self.confirmations = confirmations
        self.alwaysAllow = alwaysAllow
        self.clock = clock
        self.context = context ?? ContextAssembler(catalog: catalog)
        self.router = router
    }

    /// Creates an orchestrator that uses one provider.
    public init(
        catalog: PluginCatalog, provider: any LLMProvider, confirmations: any ConfirmationPresenter,
        clock: any Clock<Duration> = ContinuousClock(), context: ContextAssembler? = nil,
        router: any ToolRouter
    ) {
        self.init(
            catalog: catalog, providers: [provider], confirmations: confirmations, clock: clock, context: context,
            router: router)
    }

    /// Runs `request` and reports what happens.
    ///
    /// Cancel the task that reads the stream to cancel the turn: streaming stops and no tool that hasn't
    /// started will run.
    public func run(_ request: TurnRequest) -> AsyncThrowingStream<TurnEvent, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let outcome = try await self.execute(request, sink: TurnSink(continuation))
                    continuation.yield(.finished(outcome))
                    continuation.finish()
                } catch is CancellationError {
                    continuation.yield(.finished(.cancelled))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: The turn

    private func execute(_ request: TurnRequest, sink: TurnSink) async throws -> TurnOutcome {
        let control = TurnControl()
        var configuration = routing()
        configuration.staysOnDevice = configuration.staysOnDevice || request.staysOnDevice
        // The conversation's own model comes before the user's default.
        if let own = request.conversationProviderID { configuration.defaultProviderID = own }
        let route = TurnRoute(configuration: configuration, attachments: TurnAttachments(store: attachments))
        let deadline = makeDeadline(limit: request.deadline)
        let watcher = deadline.map { deadline in
            Task {
                do {
                    try await deadline.waitUntilExpired()
                    control.expire()
                } catch {}
            }
        }
        do {
            let outcome = try await TurnTimeBudget.$current.withValue(deadline) {
                try await loop(request, sink: sink, control: control, route: route)
            }
            await finish(request, route: route, watcher: watcher, deadline: deadline)
            return outcome
        } catch {
            await finish(request, route: route, watcher: watcher, deadline: deadline)
            throw error
        }
    }

    private func makeDeadline(limit: Duration?) -> (any TurnDeadline)? {
        guard let limit else { return nil }
        let clock = self.clock
        return Self.makeDeadline(on: clock, limit: limit)
    }

    /// Opens the clock existential so the deadline can be generic over it.
    private static func makeDeadline<TimeSource: Clock<Duration>>(
        on clock: TimeSource, limit: Duration
    )
        -> any TurnDeadline
    {
        ClockDeadline(clock: clock, limit: limit)
    }

    private func finish(
        _ request: TurnRequest, route: TurnRoute, watcher: Task<Void, Never>?, deadline: (any TurnDeadline)?
    ) async {
        watcher?.cancel()
        await deadline?.close()
        for provider in route.usedProviders { await provider.finishTurn(request.turnID) }
    }

    // MARK: The loop

    private func loop(
        _ request: TurnRequest, sink: TurnSink, control: TurnControl, route: TurnRoute
    ) async throws -> TurnOutcome {
        var messages = request.messages
        var steps = 0
        let ledger = CitationLedger()
        let filesByID = Dictionary(
            messages.filter { $0.role == .user }.flatMap(\.attachments).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        // What the turn starts with: restricted or untrusted history, and context from restricted plugins.
        var policy = EffectivePolicy.ofHistory(messages).combining(await context.policy(for: request.context))
        if policy != .initial { sink(.policyChanged(policy)) }
        let available = await catalog.tools().filter { request.allowedTools?.contains($0.toolID) ?? true }
        while true {
            if control.isExpired { return .needsHandoff(TurnCheckpoint(messages: messages)) }
            let asked = try await askFoldingSearch(
                messages, available: available, request: request,
                turn: Turn(
                    sink: sink, control: control, route: route, cloudAllowed: policy.cloudAllowed,
                    tainted: policy.trust == .untrusted, policy: policy, searched: SearchMark()),
                policy: &policy)
            guard case .answered(let response) = asked else { return asked.outcome }
            try Task.checkCancellation()
            if control.isExpired { return .needsHandoff(TurnCheckpoint(messages: messages)) }
            if response.calls.isEmpty { return .completed }

            messages.append(.assistant(response.text, toolCalls: response.calls).labelled(by: policy))
            let assistantIndex = messages.count - 1
            for (index, call) in response.calls.enumerated() {
                steps += 1
                if steps > request.stepLimit { return .stepLimitReached }
                try Task.checkCancellation()
                if control.isExpired {
                    return .needsHandoff(
                        TurnCheckpoint(
                            messages: Self.keepingCompleted(index, of: messages, assistantAt: assistantIndex)))
                }
                let toolTurn = ToolTurn(
                    context: request.context, tainted: policy.trust == .untrusted, sink: sink,
                    confirmations: request.confirmations ?? confirmations, ledger: ledger, files: filesByID)
                guard let run = try await performUnlessAppNeeded(call, offered: response.offered, in: toolTurn) else {
                    // The model gets no result for this call and no further request: the app asks again.
                    return .needsHandoff(
                        TurnCheckpoint(
                            messages: Self.keepingCompleted(index, of: messages, assistantAt: assistantIndex)))
                }
                policy = Self.widened(policy, by: run.policy, sink: sink)
                messages.append(.tool(run.result).labelled(by: policy))
                sink(.toolFinished(run))
            }
        }
    }

    /// Runs a call, or returns `nil` when only the app can run it.
    private func performUnlessAppNeeded(
        _ call: ToolCall, offered: [CatalogTool], in turn: ToolTurn
    ) async throws -> ToolRun? {
        do {
            return try await perform(call, offered: offered, in: turn)
        } catch is NeedsApp {
            return nil
        }
    }

    /// The policy once a tool's has been added to it, announced when it changed.
    private static func widened(_ policy: EffectivePolicy, by other: EffectivePolicy, sink: TurnSink) -> EffectivePolicy
    {
        let combined = policy.combining(other)
        if combined != policy { sink(.policyChanged(combined)) }
        return combined
    }

    /// What asking a provider came to: its response, or the end of the turn.
    private enum Asked {
        case answered(Response)
        case ended(TurnOutcome)

        /// How the turn ends when there is no response to act on.
        var outcome: TurnOutcome {
            if case .ended(let outcome) = self { return outcome }
            return .completed
        }
    }

    /// Asks the model, and folds a web search into `policy` when the model searched.
    ///
    /// The read already announced the change, so it is only folded in here.
    private func askFoldingSearch(
        _ messages: [ChatMessage], available: [CatalogTool], request: TurnRequest, turn: Turn,
        policy: inout EffectivePolicy
    ) async throws -> Asked {
        let asked = try await askOrStop(messages, available: available, request: request, turn: turn)
        if turn.searched.isSet { policy = policy.combining(.webSearch) }
        return asked
    }

    /// Asks the providers, and turns a stop into the outcome that ends the turn, keeping the text that streamed.
    private func askOrStop(
        _ messages: [ChatMessage], available: [CatalogTool], request: TurnRequest, turn: Turn
    ) async throws -> Asked {
        do {
            return .answered(
                try await ask(Prompt(messages: messages, available: available, request: request), turn: turn))
        } catch let stopped as TurnStopped {
            var kept = messages
            let policy = turn.searched.isSet ? turn.policy.combining(.webSearch) : turn.policy
            if !stopped.partialText.isEmpty { kept.append(.assistant(stopped.partialText).labelled(by: policy)) }
            return .ended(.providerStopped(stopped.stop, TurnCheckpoint(messages: kept)))
        }
    }

    /// The history with only the first `completed` calls of the assistant message at `index` kept.
    private static func keepingCompleted(
        _ completed: Int, of messages: [ChatMessage], assistantAt index: Int
    )
        -> [ChatMessage]
    {
        var kept = messages
        if completed == 0 {
            kept.remove(at: index)
        } else {
            kept[index].toolCalls = Array(kept[index].toolCalls.prefix(completed))
        }
        return kept
    }
}
