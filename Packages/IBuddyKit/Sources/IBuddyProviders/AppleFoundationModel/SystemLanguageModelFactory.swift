#if canImport(FoundationModels)
    public import FoundationModels
    public import IBuddyCore
    internal import Foundation
    internal import ImageIO

    /// Creates sessions on Apple's system language model.
    public struct SystemLanguageModelFactory: OnDeviceSessionFactory {
        let log: any LogSink
        let observer: (@Sendable (OnDeviceChoice) -> Void)?

        /// Creates the factory.
        ///
        /// - Parameters:
        ///   - log: Where a group that can't be offered is reported, with the group's id and nothing the user
        ///     wrote.
        ///   - observer: Sees the model's choices to open a group or to reply, never what was said. Only the
        ///     evals set it; the app never does.
        public init(
            log: any LogSink = DiscardingLogSink(), observer: (@Sendable (OnDeviceChoice) -> Void)? = nil
        ) {
            self.log = log
            self.observer = observer
        }

        /// Whether the system model reports that it can read images.
        public var supportsVision: Bool {
            SystemLanguageModel.default.capabilities.contains(.vision)
        }

        /// The context size the system model reports, in tokens.
        public var contextSize: Int {
            SystemLanguageModel.default.contextSize
        }

        public func makeSession(
            transcript: OnDeviceTranscript, setup: OnDeviceToolSetup, toolHandler: @escaping OnDeviceToolHandler
        ) -> any OnDeviceSession {
            var setup = setup
            var bridged = setup.tools.compactMap { definition in
                BridgedTool(definition: definition, handler: toolHandler)
            }
            if !setup.groups.isEmpty {
                let (usable, dropped) = setup.offering(translated: Set(bridged.map(\.name)))
                for (group, reason) in dropped {
                    log.logPublic(
                        .error,
                        reason == .untranslatableTool
                            ? "Tool group \(group.id) is not offered: one of its tools can't be translated."
                            : "Tool group \(group.id) is not offered: it has more tools than can be open.")
                }
                setup = usable
            }
            let offered = Set(setup.tools.map(\.name))
            bridged = bridged.filter { offered.contains($0.name) }

            if !setup.groups.isEmpty {
                return skillsSession(transcript: transcript, setup: setup, bridged: bridged)
            }
            guard case .required(let names) = setup.toolUse, bridged.contains(where: { names.contains($0.name) })
            else {
                let session = LanguageModelSession(
                    model: .default, tools: bridged,
                    transcript: TranscriptTranslator.translate(transcript, tools: bridged))
                return SystemSession(session: session)
            }
            // One session, one response: the profile requires a call until one follows the prompt, then lets the
            // model answer or call any tool, so the turn stays in one suspended response.
            let profile = RequiredFirstCallProfile(
                instructions: transcript.instructions, all: bridged,
                required: bridged.filter { names.contains($0.name) })
            // The profile carries the instructions and tools, so the history holds only the conversation.
            let history = TranscriptTranslator.translate(transcript, tools: bridged).filter {
                if case .instructions = $0 { false } else { true }
            }
            let session = LanguageModelSession(profile: profile, history: history)
            return SystemSession(session: session)
        }
    }

    /// Requires a tool call until one follows the latest prompt, then allows answering.
    ///
    /// It reads the session's own history, so the switch needs no new session and no new prompt: a new prompt
    /// turned Portuguese answers into English.
    private struct RequiredFirstCallProfile: LanguageModelSession.DynamicProfile {
        @SessionProperty(\.history) var history: Transcript.HistoryView
        let instructions: String
        let all: [any Tool]
        let required: [any Tool]

        private var calledSincePrompt: Bool {
            for entry in history.reversed() {
                switch entry {
                case .prompt: return false
                case .toolCalls: return true
                default: continue
                }
            }
            return false
        }

        var body: some LanguageModelSession.DynamicProfile {
            if calledSincePrompt {
                LanguageModelSession.Profile {
                    Instructions(instructions)
                    all
                }
                .toolCallingMode(.allowed)
            } else {
                LanguageModelSession.Profile {
                    Instructions(instructions)
                    required
                }
                .toolCallingMode(.required)
            }
        }
    }

    /// Decodes the prepared image bytes the provider receives.
    enum ImageDecoding {
        static func cgImage(from data: Data) -> CGImage? {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
    }

    /// Reads the system model's availability.
    public struct SystemLanguageModelAvailability: OnDeviceAvailabilitySource {
        /// Creates the source.
        public init() {}

        /// The system model's availability.
        ///
        /// In the Simulator this is the host Mac's model, which the Simulator sends its requests to. That only works
        /// when the Simulator's iOS version matches the Mac's OS version. Otherwise the model reports itself
        /// available but generating fails.
        public func current() async -> OnDeviceAvailability {
            switch SystemLanguageModel.default.availability {
            case .available: .available
            case .unavailable(.deviceNotEligible): .deviceNotEligible
            case .unavailable(.appleIntelligenceNotEnabled): .appleIntelligenceNotEnabled
            case .unavailable: .modelNotReady
            }
        }
    }

    /// Builds the framework's conversation from the provider's own.
    ///
    /// Each entry keeps its role, so the model can tell its own earlier answers from what the user said.
    enum TranscriptTranslator {
        static func translate(_ transcript: OnDeviceTranscript, tools: [any Tool]) -> Transcript {
            var entries: [Transcript.Entry] = []
            if !transcript.instructions.isEmpty || !tools.isEmpty {
                entries.append(
                    .instructions(
                        Transcript.Instructions(
                            segments: transcript.instructions.isEmpty ? [] : [text(transcript.instructions)],
                            toolDefinitions: tools.map { Transcript.ToolDefinition(tool: $0) })))
            }
            for entry in transcript.entries {
                switch entry {
                case .prompt(let content):
                    entries.append(.prompt(Transcript.Prompt(segments: [text(content)])))
                case .imagePrompt(let content, let images):
                    entries.append(.prompt(Transcript.Prompt(segments: [text(content)] + imageSegments(images))))
                case .response(let content):
                    entries.append(.response(Transcript.Response(assetIDs: [], segments: [text(content)])))
                case .toolCalls(let calls):
                    entries.append(.toolCalls(Transcript.ToolCalls(calls.map(toolCall(for:)))))
                case .toolOutput(let callID, let name, let content):
                    entries.append(
                        .toolOutput(Transcript.ToolOutput(id: callID, toolName: name, segments: [text(content)])))
                }
            }
            return Transcript(entries: entries)
        }

        /// The images as transcript segments.
        private static func imageSegments(_ images: [ImageInput]) -> [Transcript.Segment] {
            images.compactMap { input in
                guard let image = ImageDecoding.cgImage(from: input.data) else { return nil }
                return .attachment(
                    Transcript.AttachmentSegment(
                        content: .image(Transcript.ImageAttachment(image)), label: input.filename))
            }
        }

        private static func text(_ content: String) -> Transcript.Segment {
            .text(Transcript.TextSegment(content: content))
        }

        private static func toolCall(for call: ToolCall) -> Transcript.ToolCall {
            let json = (try? JSONEncoder().encode(call.arguments)).flatMap { String(bytes: $0, encoding: .utf8) }
            let arguments = json.flatMap { try? GeneratedContent(json: $0) } ?? GeneratedContent(properties: [:])
            return Transcript.ToolCall(id: call.id, toolName: call.name, arguments: arguments)
        }
    }

    /// A Foundation Models session behind the provider's seam.
    struct SystemSession: OnDeviceSession {
        // SAFETY of Sendable: LanguageModelSession is Sendable and only used from one respond stream at a time.
        let session: LanguageModelSession

        func respond(to prompt: String) -> AsyncThrowingStream<String, any Error> {
            respond(to: prompt, images: [])
        }

        func respond(to prompt: String, images: [ImageInput]) -> AsyncThrowingStream<String, any Error> {
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        for try await snapshot in stream(prompt, images: images) {
                            continuation.yield(snapshot.content)
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: Self.map(error))
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }

        /// The framework's stream for the prompt, with its images.
        private func stream(_ prompt: String, images: [ImageInput]) -> LanguageModelSession.ResponseStream<String> {
            if !images.isEmpty {
                let attachments = images.compactMap { input in
                    ImageDecoding.cgImage(from: input.data).map { Attachment($0).label(input.filename) }
                }
                return session.streamResponse(
                    to: Prompt {
                        prompt
                        for attachment in attachments { attachment }
                    })
            }
            return session.streamResponse(to: prompt)
        }

        static func map(_ error: any Error) -> any Error { SystemModelErrors.map(error) }
    }

    /// Turns the framework's errors into the provider's typed errors.
    ///
    /// On iOS 27 the model throws `LanguageModelError` and `SystemLanguageModel.Error`. Error text is never
    /// kept: the framework's descriptions can quote the prompt.
    enum SystemModelErrors {
        static func map(_ error: any Error) -> any Error {
            if error is CancellationError { return error }
            if let failure = error as? LanguageModelError {
                switch failure {
                case .contextSizeExceeded: return ProviderError.contextTooLong
                case .rateLimited: return ProviderError.rateLimited
                case .timeout: return ProviderError.network
                case .guardrailViolation, .refusal: return ProviderError.declined
                default: return ProviderError.unknown
                }
            }
            if let failure = error as? SystemLanguageModel.Error {
                switch failure {
                case .assetsUnavailable: return ProviderError.unavailable(.modelNotReady)
                default: return ProviderError.unknown
                }
            }
            return ProviderError.unknown
        }
    }

    /// A tool the model can call.
    ///
    /// Running it is the agent's job: this suspends until the agent returns a result.
    struct BridgedTool: Tool {
        let name: String
        let description: String
        let parameters: GenerationSchema
        let handler: OnDeviceToolHandler

        init?(definition: ToolDefinition, handler: @escaping OnDeviceToolHandler) {
            guard let schema = SchemaTranslator.generationSchema(for: definition) else { return nil }
            self.name = definition.name
            self.description = definition.description
            self.parameters = schema
            self.handler = handler
        }

        func call(arguments: GeneratedContent) async throws -> String {
            let json =
                (try? JSONDecoder().decode(JSONValue.self, from: Data(arguments.jsonString.utf8))) ?? .object([:])
            return try await handler(name, json)
        }
    }

    /// Translates the tool's JSON Schema into the framework's schema type.
    enum SchemaTranslator {
        /// The schema of a tool that takes no arguments.
        static func noArguments(named name: String) -> GenerationSchema? {
            generationSchema(
                for: ToolDefinition(
                    name: name, description: "", parameters: .object(properties: [:], required: [], description: nil)))
        }

        static func generationSchema(for definition: ToolDefinition) -> GenerationSchema? {
            let root = dynamic(definition.parameters, name: definition.name)
            return try? GenerationSchema(root: root, dependencies: [])
        }

        private static func dynamic(_ schema: JSONSchema, name: String) -> DynamicGenerationSchema {
            switch schema {
            case .string(_, let allowed?) where !allowed.isEmpty:
                DynamicGenerationSchema(name: name, anyOf: allowed)
            case .string: DynamicGenerationSchema(type: String.self)
            case .number: DynamicGenerationSchema(type: Double.self)
            case .integer: DynamicGenerationSchema(type: Int.self)
            case .boolean: DynamicGenerationSchema(type: Bool.self)
            case .array(let items, _): DynamicGenerationSchema(arrayOf: dynamic(items, name: name + "Item"))
            case .object(let properties, let required, let description):
                DynamicGenerationSchema(
                    name: name, description: description,
                    properties: properties.sorted { $0.key < $1.key }.map { key, value in
                        DynamicGenerationSchema.Property(
                            name: key, description: summary(of: value),
                            schema: dynamic(value, name: key), isOptional: !required.contains(key))
                    })
            }
        }

        private static func summary(of schema: JSONSchema) -> String? {
            switch schema {
            case .string(let description, _), .number(let description), .integer(let description),
                .boolean(let description), .array(_, let description), .object(_, _, let description):
                description
            }
        }
    }
#endif
