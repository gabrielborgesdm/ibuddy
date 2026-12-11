internal import Foundation
internal import IBuddyCore
internal import IBuddyPluginSDK
internal import Synchronization

/// Choosing a provider for each request, fitting the request to it, and reading its answer.
extension Orchestrator {
    struct Prompt {
        let messages: [ChatMessage]
        let available: [CatalogTool]
        let request: TurnRequest
    }

    struct Turn {
        let sink: TurnSink
        let control: TurnControl
        let route: TurnRoute
        /// Whether everything in the turn so far may be sent to a cloud provider.
        let cloudAllowed: Bool
        /// Whether untrusted content has entered the turn.
        let tainted: Bool
    }

    /// Picks a provider and asks it.
    ///
    /// If the provider can't be reached before it has produced anything, the
    /// turn is retried once on the next one.
    func ask(_ prompt: Prompt, turn: Turn) async throws -> Response {
        var ids: [ProviderID]
        switch ModelRoutingPolicy.decide(
            configuration: turn.route.configuration, providers: await statuses(), cloudAllowed: turn.cloudAllowed)
        {
        case .serve(let chosen): ids = chosen
        case .fail(let failure): throw failure
        }
        // Once a provider has started answering, the rest of the turn stays with it if it still may.
        if let serving = turn.route.serving, let position = ids.firstIndex(of: serving) {
            ids.insert(ids.remove(at: position), at: 0)
        }
        let attempts = Array(ids.prefix(2))
        for (index, id) in attempts.enumerated() {
            guard let provider = providers.first(where: { $0.id == id }) else { continue }
            if turn.route.serving != id {
                turn.route.use(provider)
                turn.sink(.providerChanged(id))
            }
            let progress = Progress()
            do {
                return try await ask(provider, prompt, turn: turn, progress: progress)
            } catch let error as ProviderError
                where Self.allowsFallback(error) && !progress.started
                && index < attempts.count - 1
            {
                continue
            }
        }
        throw ProviderError.unknown
    }

    /// Errors that mean "this provider can't be reached", as opposed to "this request is wrong".
    static func allowsFallback(_ error: ProviderError) -> Bool {
        switch error {
        case .network, .unavailable: true
        case .rateLimited, .contextTooLong, .cancelled, .unknown: false
        }
    }

    func statuses() async -> [ProviderStatus] {
        var result: [ProviderStatus] = []
        for provider in providers {
            result.append(
                ProviderStatus(
                    id: provider.id, displayName: provider.displayName, isOnDevice: provider.capabilities.isOnDevice,
                    availability: await provider.availability()))
        }
        return result
    }

    /// Fits the request to the provider's window and asks it.
    ///
    /// If the provider still says the request is too long before it has produced anything, the request is
    /// fitted again with a tighter margin and sent once more.
    func ask(
        _ provider: any LLMProvider, _ prompt: Prompt, turn: Turn, progress: Progress
    ) async throws -> Response {
        let (messages, available, request) = (prompt.messages, prompt.available, prompt.request)
        var system = await context.systemMessage(
            for: request.context, destination: provider.capabilities.isOnDevice ? .onDevice : .cloud)
        if turn.tainted { system += "\n\n" + UntrustedContentWrapper.systemNotice }
        let offered =
            provider.capabilities.supportsToolCalling ? select(from: available, for: messages, provider: provider) : []
        let definitions = offered.map {
            ToolDefinition(name: $0.modelName, description: $0.tool.description, parameters: $0.tool.parameters)
        }
        let budget = ContextBudget(estimator: provider.tokenEstimator)
        var margin = ContextBudget.defaultMargin
        while true {
            let fitted = try budget.fit(
                system: system, messages: messages, tools: definitions,
                window: provider.capabilities.contextWindowTokens, margin: margin)
            do {
                let chat = ChatRequest(turnID: request.turnID, messages: fitted.messages, tools: definitions)
                let read = try await read(
                    provider.stream(chat), sink: turn.sink, control: turn.control, progress: progress)
                return Response(text: read.text, calls: read.calls, offered: offered)
            } catch ProviderError.contextTooLong where margin < ContextBudget.retryMargin && !progress.started {
                margin = ContextBudget.retryMargin
            }
        }
    }

    /// What the model said, and which tools it had been offered.
    struct Response {
        let text: String
        let calls: [ToolCall]
        let offered: [CatalogTool]
    }

    /// The tools to offer for the current user message, within what `provider` can take.
    func select(
        from available: [CatalogTool], for messages: [ChatMessage], provider: any LLMProvider
    ) -> [CatalogTool] {
        let currentStart = messages.lastIndex { $0.role == .user } ?? messages.count
        let text = currentStart < messages.count ? messages[currentStart].content : ""
        return router.select(
            from: available,
            for: ToolRoutingRequest(
                text: text, history: Array(messages[..<currentStart]), maxTools: provider.capabilities.maxTools))
    }

    /// Reads one model response.
    ///
    /// The deadline can cut it short without cancelling the turn.
    func read(
        _ stream: AsyncThrowingStream<ChatEvent, any Error>, sink: TurnSink, control: TurnControl,
        progress: Progress
    ) async throws -> (text: String, calls: [ToolCall]) {
        let collected = Mutex<(text: String, calls: [ToolCall])>(("", []))
        let reading = Task {
            for try await event in stream {
                switch event {
                case .text(let fragment):
                    progress.markStarted()
                    collected.withLock { $0.text += fragment }
                    sink(.text(fragment))
                case .toolCall(let call):
                    progress.markStarted()
                    collected.withLock { $0.calls.append(call) }
                case .finished: break
                }
            }
        }
        control.setReading(reading)
        defer { control.setReading(nil) }
        try await withTaskCancellationHandler {
            try await reading.value
        } onCancel: {
            reading.cancel()
        }
        return collected.withLock { $0 }
    }
}

extension Orchestrator {
    /// Whether each provider can serve requests right now, for Settings.
    public func providerStatuses() async -> [ProviderStatus] {
        await statuses()
    }
}
