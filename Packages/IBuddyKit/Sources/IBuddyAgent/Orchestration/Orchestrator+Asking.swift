internal import Foundation
public import IBuddyCore
internal import IBuddyPluginSDK
internal import IBuddyServices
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
        /// The turn's policy before this request.
        let policy: EffectivePolicy
        /// Set when the model searches the web during this request.
        let searched: SearchMark
    }

    /// A turn that ends because its provider can't serve it, with the text it had streamed.
    struct TurnStopped: Error {
        let stop: ProviderStop
        let partialText: String
    }

    /// Picks a provider and asks it.
    ///
    /// In the switching mode, if the provider can't be reached before it has produced anything, the turn is
    /// retried once on the next one. In every other case a provider that can't serve ends the turn with a
    /// ``TurnStopped``, and no other provider is asked.
    func ask(_ prompt: Prompt, turn: Turn) async throws -> Response {
        var ids = try await providersToTry(for: prompt, turn: turn)
        // Once a provider has started answering, the rest of the turn stays with it if it still may.
        if let serving = turn.route.serving, let position = ids.firstIndex(of: serving) {
            ids.insert(ids.remove(at: position), at: 0)
        }
        let attempts = Array(ids.prefix(2))
        await preloadAttachments(
            prompt, candidates: attempts.compactMap { id in providers.first { $0.id == id } }, turn)
        for (index, id) in attempts.enumerated() {
            guard let provider = providers.first(where: { $0.id == id }) else { continue }
            if turn.route.serving != id {
                turn.route.use(provider)
                turn.sink(.providerChanged(id))
            }
            let progress = Progress()
            do {
                return try await ask(provider, prompt, turn: turn, progress: progress)
            } catch let error as ProviderError {
                guard let reason = Self.stopReason(for: error) else { throw error }
                if Self.allowsFallback(error) && !progress.started && index < attempts.count - 1 { continue }
                throw TurnStopped(
                    stop: await stop(for: provider, reason: reason, turn: turn, prompt: prompt),
                    partialText: progress.text)
            }
        }
        throw ProviderError.unknown
    }

    /// Reads, before the first request, the files of every message that any of `candidates` could keep.
    ///
    /// The conversation is fitted to the largest window among them, with no system prompt or tools, which keeps at
    /// least as many messages as any real request will. Images are read when any of them reads images. Later
    /// requests of the turn find the files already read, so none is opened after the device may have locked.
    private func preloadAttachments(_ prompt: Prompt, candidates: [any LLMProvider], _ turn: Turn) async {
        guard prompt.messages.contains(where: { !$0.attachments.isEmpty }) else { return }
        let capabilities = candidates.map { ($0, $0.capabilities(forModel: prompt.request.modelIDs[$0.id])) }
        guard let widest = capabilities.max(by: { $0.1.contextWindowTokens < $1.1.contextWindowTokens }) else {
            return
        }
        let readsImages = capabilities.contains { $0.1.supportsVision }
        let budget = ContextBudget(
            estimator: widest.0.tokenEstimator,
            tokensPerImage: capabilities.map(\.1.tokensPerImage).min() ?? widest.1.tokensPerImage,
            readsImages: readsImages)
        // When even the newest message doesn't fit, the request fails on its own; only its files are read.
        let kept =
            (try? budget.fit(
                system: "", messages: prompt.messages, tools: [], window: widest.1.contextWindowTokens,
                margin: ContextBudget.defaultMargin
            ).messages) ?? prompt.messages.suffix(1)
        await turn.route.attachments.preload(Array(kept), readsImages: readsImages)
    }

    /// The providers allowed to serve the request, in the order to try them.
    private func providersToTry(for prompt: Prompt, turn: Turn) async throws -> [ProviderID] {
        let known = await statuses(models: prompt.request.modelIDs)
        let configuration = turn.route.configuration
        let images = Self.imageCount(in: prompt.messages)
        if let forced = prompt.request.provider {
            guard let status = known.first(where: { $0.id == forced }) else { throw ProviderError.unknown }
            if (!turn.cloudAllowed || configuration.staysOnDevice) && !status.isOnDevice {
                throw TurnStopped(
                    stop: stop(for: status, .dataMustStayOnDevice, known, turn, images: images),
                    partialText: "")
            }
            if case .unavailable(let why) = status.availability {
                throw TurnStopped(
                    stop: stop(for: status, .unavailable(why), known, turn, images: images),
                    partialText: "")
            }
            if let reason = status.imageFit(images).reason(among: known) {
                throw TurnStopped(
                    stop: stop(for: status, reason, known, turn, images: images), partialText: "")
            }
            return [forced]
        }
        switch ModelRoutingPolicy.decide(
            configuration: configuration, providers: known, cloudAllowed: turn.cloudAllowed, imageCount: images)
        {
        case .serve(let chosen):
            announceStayingOnDevice(serving: chosen.first, known: known, turn: turn)
            return chosen
        case .stop(let stop): throw TurnStopped(stop: stop, partialText: "")
        }
    }

    /// In the switching mode, restricted content moves the turn on-device without asking.
    ///
    /// Say so once, so the
    /// conversation stays there.
    private func announceStayingOnDevice(serving: ProviderID?, known: [ProviderStatus], turn: Turn) {
        let configuration = turn.route.configuration
        guard !turn.cloudAllowed, configuration.mode == .fallbackChain, !configuration.staysOnDevice,
            let serving, known.first(where: { $0.id == serving })?.isOnDevice == true,
            case .serve(let unrestricted) = ModelRoutingPolicy.decide(
                configuration: configuration, providers: known, cloudAllowed: true),
            let first = unrestricted.first, known.first(where: { $0.id == first })?.isOnDevice == false,
            turn.route.markAnnouncedStayingOnDevice()
        else { return }
        turn.sink(.conversationStaysOnDevice)
    }

    private func stop(
        for provider: any LLMProvider, reason: StopReason, turn: Turn, prompt: Prompt
    ) async -> ProviderStop {
        let known = await statuses(models: prompt.request.modelIDs)
        let status =
            known.first { $0.id == provider.id }
            ?? ProviderStatus(
                id: provider.id, displayName: provider.displayName, isOnDevice: provider.capabilities.isOnDevice,
                availability: .available)
        // A model that declined will be asked again with the same pictures, so the model offered instead must read
        // them too: the ones a tool returned count, not only the ones the user sent. (An ordinary request doesn't
        // count them: a model that can't see a tool's image reads its notes and goes on.)
        let images =
            Self.imageCount(in: prompt.messages) + (reason == .declined ? Self.toolImageCount(in: prompt.messages) : 0)
        return stop(for: status, reason, known, turn, images: images)
    }

    /// How many images the tool results of the current turn hold: those after the user's last message.
    static func toolImageCount(in messages: [ChatMessage]) -> Int {
        guard let last = messages.lastIndex(where: { $0.role == .user }) else { return 0 }
        return messages[(last + 1)...].reduce(0) { $0 + ($1.toolResult?.images.count ?? 0) }
    }

    private func stop(
        for status: ProviderStatus, _ reason: StopReason, _ known: [ProviderStatus], _ turn: Turn, images: Int
    ) -> ProviderStop {
        ModelRoutingPolicy.stop(
            for: status, reason: reason, configuration: turn.route.configuration, providers: known,
            cloudAllowed: turn.cloudAllowed, imageCount: images)
    }

    /// How many images the current user message has.
    static func imageCount(in messages: [ChatMessage]) -> Int {
        messages.last { $0.role == .user }?.attachments.filter { $0.kind == .image }.count ?? 0
    }

    /// Why a provider's failure ends the turn, or `nil` when it fails the turn instead.
    static func stopReason(for error: ProviderError) -> StopReason? {
        switch error {
        case .network: .network
        case .rateLimited: .rateLimited
        case .declined: .declined
        case .unavailable(.modelNotOffered): .modelNotOffered
        case .unavailable(let reason): .unavailable(reason)
        case .contextTooLong, .cancelled, .unknown: nil
        }
    }

    /// Failures that mean "this provider can't be reached", so the switching mode may try the next one.
    static func allowsFallback(_ error: ProviderError) -> Bool {
        switch error {
        case .network, .unavailable: true
        case .rateLimited, .declined, .contextTooLong, .cancelled, .unknown: false
        }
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
        let capabilities = provider.capabilities(forModel: request.modelIDs[provider.id])
        let selection =
            capabilities.supportsToolCalling
            ? await select(from: available, for: messages, provider: provider, request: request, turn: turn)
            : ToolSelection(tools: [])
        let offered = selection.tools
        let definitions = offered.map {
            ToolDefinition(name: $0.modelName, description: $0.tool.description, parameters: $0.tool.parameters)
        }
        let toolUse = Self.toolUse(selection, messages: messages, capabilities: capabilities)
        // Groups only go to a provider that opens them, and never with a required call.
        let groups = capabilities.supportsToolGroups && !Self.isRequired(toolUse) ? selection.groups : []
        // The window holds the tools in no group and only as many grouped tools as can be open at once.
        let counted = ToolGroupBudget(definitions: definitions, groups: groups, capabilities: capabilities)
        try await checkImagesFit(
            provider, system: system, counted: counted, prompt: prompt, turn: turn)
        let budget = ContextBudget(
            estimator: provider.tokenEstimator, tokensPerImage: capabilities.tokensPerImage,
            readsImages: capabilities.supportsVision)
        var margin = ContextBudget.defaultMargin
        while true {
            let fitted = try budget.fit(
                system: system, messages: messages,
                tools: counted.countedDefinitions(estimator: provider.tokenEstimator),
                reservedTokens: counted.overheadTokens(estimator: provider.tokenEstimator),
                window: capabilities.contextWindowTokens, margin: margin)
            do {
                // The files were read when the turn started; this only builds the parts of the messages kept.
                let resolved = await turn.route.attachments.resolve(
                    fitted.messages, readsImages: capabilities.supportsVision, allowances: fitted.documentAllowances,
                    naming: offered.contains { $0.tool.usesAttachments } ? ToolAttachments.ids(in: messages) : [])
                await announceTruncation(resolved.truncated, provider: provider, prompt: prompt, turn: turn)
                let chat = ChatRequest(
                    turnID: request.turnID, messages: resolved.messages, tools: definitions,
                    modelID: request.modelIDs[provider.id],
                    webSearch: capabilities.supportsWebSearch && request.allowedTools == nil,
                    toolUse: toolUse, toolGroups: groups)
                let read = try await read(provider.stream(chat), turn: turn, progress: progress)
                return Response(text: read.text, calls: read.calls, offered: offered)
            } catch ProviderError.contextTooLong where margin < ContextBudget.retryMargin && !progress.started {
                margin = ContextBudget.retryMargin
            }
        }
    }

    /// Stops the turn when the current message has more images than the model can take.
    ///
    /// The composer warns about the same number before sending. This is the check with what the request really
    /// holds: the typed text and the tools that were chosen.
    private func checkImagesFit(
        _ provider: any LLMProvider, system: String, counted: ToolGroupBudget, prompt: Prompt, turn: Turn
    ) async throws {
        let capabilities = provider.capabilities(forModel: prompt.request.modelIDs[provider.id])
        let images = Self.imageCount(in: prompt.messages)
        guard images > 0, capabilities.supportsVision else { return }
        let estimator = provider.tokenEstimator
        let fixed = counted.worstCaseFixedTokens(system: system, estimator: estimator)
        let typed = prompt.messages.last { $0.role == .user }.map { estimator.estimateTokens(in: $0.content) } ?? 0
        let limit = ImageCapacity.maxImages(
            window: capabilities.contextWindowTokens, fixed: fixed, typedText: typed,
            tokensPerImage: capabilities.tokensPerImage)
        guard images > limit else { return }
        throw TurnStopped(
            stop: await stop(for: provider, reason: .tooManyImages(limit: limit), turn: turn, prompt: prompt),
            partialText: "")
    }

    /// Tells the caller, once per turn, which documents were cut, and names a model with a larger window.
    private func announceTruncation(
        _ files: [TruncationNotice.File], provider: any LLMProvider, prompt: Prompt, turn: Turn
    ) async {
        guard !files.isEmpty, turn.route.markAnnouncedTruncation() else { return }
        let larger = await largerModel(than: provider, prompt: prompt, turn)
        turn.sink(.attachmentsTruncated(TruncationNotice(files: files, largerModelName: larger)))
    }

    /// The first available, allowed provider whose model for this conversation has a larger window than the one
    /// that served, if there is one.
    private func largerModel(than provider: any LLMProvider, prompt: Prompt, _ turn: Turn) async -> String? {
        let models = prompt.request.modelIDs
        let window = provider.capabilities(forModel: models[provider.id]).contextWindowTokens
        guard !turn.route.configuration.staysOnDevice, turn.route.configuration.effectiveMode != .onDeviceOnly else {
            return nil
        }
        for other in providers where other.id != provider.id {
            let capabilities = other.capabilities(forModel: models[other.id])
            guard capabilities.contextWindowTokens > window, turn.cloudAllowed || capabilities.isOnDevice else {
                continue
            }
            if await other.availability().isAvailable { return other.displayName }
        }
        return nil
    }

    /// What the model said, and which tools it had been offered.
    struct Response {
        let text: String
        let calls: [ToolCall]
        let offered: [CatalogTool]
    }

    /// The tools to offer for the current user message, within what `provider` can take.
    ///
    /// They are chosen once for the turn and provider, and every request of the turn offers the same ones. A turn
    /// that moves to another provider is routed again for it, since what it can open differs.
    func select(
        from available: [CatalogTool], for messages: [ChatMessage], provider: any LLMProvider, request: TurnRequest,
        turn: Turn
    ) async -> ToolSelection {
        if let chosen = turn.route.selection(for: provider.id) { return chosen }
        let currentStart = messages.lastIndex { $0.role == .user } ?? messages.count
        let capabilities = provider.capabilities(forModel: request.modelIDs[provider.id])
        let selection = await router.select(
            from: available,
            for: ToolRoutingRequest(
                history: Array(messages[..<currentStart]), maxTools: capabilities.maxTools,
                supportsToolGroups: capabilities.supportsToolGroups, allowedToolIDs: request.allowedTools))
        // A turn that was cancelled while choosing keeps nothing, and is about to end.
        if !Task.isCancelled { turn.route.remember(selection, for: provider.id) }
        return selection
    }

    /// Reads one model response.
    ///
    /// The deadline can cut it short without cancelling the turn.
    ///
    /// A web search makes the turn untrusted the moment it starts, before anything that follows it in the
    /// response, so a turn stopped mid-search is saved as untrusted too. Searches in a row show one status.
    func read(
        _ stream: AsyncThrowingStream<ChatEvent, any Error>, turn: Turn, progress: Progress
    ) async throws -> (text: String, calls: [ToolCall]) {
        let (sink, control) = (turn.sink, turn.control)
        let collected = Mutex(ReadState())
        let reading = Task {
            for try await event in stream {
                switch event {
                case .text(let fragment):
                    progress.markStarted()
                    progress.append(fragment)
                    collected.withLock {
                        $0.text += fragment
                        $0.searching = false
                    }
                    sink(.text(fragment))
                case .toolCall(let call):
                    progress.markStarted()
                    collected.withLock {
                        $0.calls.append(call)
                        $0.searching = false
                    }
                case .webSearch(.started):
                    progress.markStarted()
                    Self.markSearch(in: turn)
                    if collected.withLock({ $0.openSearch() }) { sink(.toolStatus(ToolStatusText.searchingWeb)) }
                case .webSearch(.finished):
                    // A search the stream reports only when it ends still makes the turn untrusted.
                    progress.markStarted()
                    Self.markSearch(in: turn)
                case .citation(let citation):
                    // A cited page is a web result, even with no search event before it.
                    Self.markSearch(in: turn)
                    sink(.citation(citation))
                case .finished:
                    if collected.withLock({ $0.searching }) { sink(.toolStatusEnded) }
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
        return collected.withLock { ($0.text, $0.calls) }
    }

    /// Marks the turn as having searched, and on its first search announces the turn's untrusted policy.
    private static func markSearch(in turn: Turn) {
        guard turn.searched.mark() else { return }
        let widened = turn.policy.combining(.webSearch)
        if widened != turn.policy { turn.sink(.policyChanged(widened)) }
    }
}
