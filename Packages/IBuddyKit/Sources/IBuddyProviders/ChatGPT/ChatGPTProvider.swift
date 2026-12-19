public import Foundation
public import IBuddyCore

/// Answers with the user's ChatGPT plan, through OpenAI's Responses API.
///
/// The provider knows nothing about signing in. It asks its ``AccessTokenSource`` for a token at the start
/// of every request, and sends the request again once, with a renewed token, if OpenAI rejects the first.
/// It also sends it again once without web search, if OpenAI refuses search for the account.
/// It never retries anything else: a stop is the user's call.
public struct ChatGPTProvider: LLMProvider {
    public let id: ProviderID = .chatGPT
    public let displayName = "ChatGPT"

    private let http: any HTTPClient
    private let tokens: any AccessTokenSource
    private let model: @Sendable () -> String?
    private let contextWindow: @Sendable (String) -> Int?
    private let isOffered: @Sendable (String) -> Bool
    private let modelRejected: @Sendable (String) async -> Void
    private let allowsWebSearch: @Sendable (String) -> Bool
    private let webSearchRefused: @Sendable (String) async -> Void
    private let endpoint: URL

    /// OpenAI's API base address.
    public static let openAIBaseURL: URL = {
        guard let url = URL(string: "https://api.openai.com/v1") else {
            preconditionFailure("OpenAI's base address is a valid URL literal")
        }
        return url
    }()

    /// The context window assumed when the model list doesn't report one.
    static let fallbackContextWindow = 128_000

    /// What an image of at most 2048 px costs at `detail: auto`.
    static let tokensPerImage = 1_100

    /// Creates the provider.
    ///
    /// - Parameters:
    ///   - http: Sends the requests. It must stream with `lines(for:)`.
    ///   - tokens: Gives the access token, renews it and ends the session.
    ///   - model: The slug of the model to use, or `nil` while none is chosen or the welcome sheet is still open.
    ///   - contextWindow: A model's context window by slug, when its list entry reported one.
    ///   - isOffered: Whether the account offers the model `slug`. It is `true` while the list hasn't been read.
    ///   - modelRejected: Called with the slug when OpenAI says it doesn't offer the model.
    ///   - allowsWebSearch: Whether to offer web search with the model `slug`. It is `false` once OpenAI refused it.
    ///   - webSearchRefused: Called with the slug when OpenAI refuses web search for the account.
    ///   - baseURL: OpenAI's API base address.
    public init(
        http: any HTTPClient, tokens: any AccessTokenSource, model: @escaping @Sendable () -> String?,
        contextWindow: @escaping @Sendable (String) -> Int? = { _ in nil },
        isOffered: @escaping @Sendable (String) -> Bool = { _ in true },
        modelRejected: @escaping @Sendable (String) async -> Void = { _ in },
        allowsWebSearch: @escaping @Sendable (String) -> Bool = { _ in true },
        webSearchRefused: @escaping @Sendable (String) async -> Void = { _ in },
        baseURL: URL = Self.openAIBaseURL
    ) {
        self.http = http
        self.tokens = tokens
        self.model = model
        self.contextWindow = contextWindow
        self.isOffered = isOffered
        self.modelRejected = modelRejected
        self.allowsWebSearch = allowsWebSearch
        self.webSearchRefused = webSearchRefused
        self.endpoint = baseURL.appending(path: "responses")
    }

    public var capabilities: ProviderCapabilities { capabilities(forModel: nil) }

    public func capabilities(forModel id: String?) -> ProviderCapabilities {
        let slug = id ?? model()
        return ProviderCapabilities(
            supportsStreaming: true, supportsToolCalling: true, supportsVision: true,
            supportsWebSearch: slug.map(allowsWebSearch) ?? true, isOnDevice: false,
            contextWindowTokens: slug.flatMap(contextWindow) ?? Self.fallbackContextWindow, knowledgeCutoff: nil,
            maxTools: 32, tokensPerImage: Self.tokensPerImage)
    }

    public func availability() async -> ProviderAvailability {
        if let reason = await tokens.missingSessionReason() { return .unavailable(reason) }
        return model() == nil ? .unavailable(.missingConfiguration) : .available
    }

    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<ChatEvent, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await run(request, into: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: ChatGPTErrorMapping.providerError(for: error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Running a request

    private func run(
        _ request: ChatRequest, into continuation: AsyncThrowingStream<ChatEvent, any Error>.Continuation
    ) async throws {
        // Nothing is sent before the welcome sheet is accepted, whatever model the conversation names.
        guard let chosen = model() else { throw ProviderError.unavailable(.missingConfiguration) }
        let slug = request.modelID ?? chosen
        guard isOffered(slug) else { throw ProviderError.unavailable(.modelNotOffered) }
        var webSearch = request.webSearch
        var body = try ResponsesMapping.body(for: request, model: slug)
        var token = try await tokens.accessToken()
        var renewed = false
        while true {
            let (response, lines) = try await http.lines(for: httpRequest(body: body, token: token))
            if (200..<300).contains(response.statusCode) {
                try await read(lines, into: continuation, model: slug)
                return
            }
            let error = ChatGPTErrorMapping.error(status: response.statusCode, body: try await text(of: lines))
            switch ChatGPTErrorMapping.action(for: error, offeredWebSearch: webSearch) {
            case .renewAndRetry where !renewed:
                renewed = true
                token = try await renewedToken(after: token)
            case .renewAndRetry:
                try await endRejectedSession()
            case .dropWebSearchAndRetry:
                // Offering search again is what made it refused, so the resend can't loop.
                webSearch = false
                await webSearchRefused(slug)
                body = try ResponsesMapping.body(for: request, model: slug, withoutWebSearch: true)
            case let action:
                try await perform(action, model: slug)
                return
            }
        }
    }

    /// Reads a successful stream, passing each event on, and fails if it ends without completing.
    private func read(
        _ lines: AsyncThrowingStream<String, any Error>,
        into continuation: AsyncThrowingStream<ChatEvent, any Error>.Continuation, model slug: String
    ) async throws {
        var sse = SSEParser()
        var parser = ResponsesStreamParser()
        do {
            for try await line in lines {
                if let event = sse.feed(line) {
                    for chatEvent in try parser.consume(event) { continuation.yield(chatEvent) }
                    if parser.isFinished { return }
                }
            }
            if let event = sse.finish() {
                for chatEvent in try parser.consume(event) { continuation.yield(chatEvent) }
            }
        } catch let error as ChatGPTAPIError {
            try await perform(ChatGPTErrorMapping.action(for: error), model: slug)
            return
        }
        try Task.checkCancellation()
        if !parser.isFinished { throw ProviderError.network }
    }

    /// Carries out what a failure calls for, and throws the error it maps to.
    private func perform(_ action: ChatGPTFailureAction, model slug: String) async throws {
        switch action {
        case .fail(let error):
            throw error
        case .endSession(let reason, let error):
            await tokens.endSession(reason)
            throw error
        case .modelRejected:
            await modelRejected(slug)
            throw ProviderError.unavailable(.modelNotOffered)
        case .renewAndRetry:
            try await endRejectedSession()
        case .dropWebSearchAndRetry:
            // Only an HTTP refusal is resent. One inside a stream that already started fails the turn.
            throw ProviderError.unknown
        }
    }

    /// The session is rejected and renewing didn't help.
    private func endRejectedSession() async throws {
        await tokens.endSession(.signedOut)
        throw ProviderError.unavailable(.signedOut)
    }

    /// A renewed token, or the end of the session when OpenAI won't renew it.
    private func renewedToken(after token: String) async throws -> String {
        do {
            return try await tokens.renewAfterRejection(of: token)
        } catch ProviderError.unavailable(.signedOut) {
            try await endRejectedSession()
            throw ProviderError.unavailable(.signedOut)
        }
    }

    private func httpRequest(body: Data, token: String) -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        return request
    }

    private func text(of lines: AsyncThrowingStream<String, any Error>) async throws -> String {
        var collected: [String] = []
        for try await line in lines { collected.append(line) }
        return collected.joined(separator: "\n")
    }
}
