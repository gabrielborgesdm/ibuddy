#if canImport(FoundationModels)
    public import FoundationModels
    public import IBuddyCore
    internal import Foundation
    internal import ImageIO

    /// Creates sessions on Apple's system language model.
    public struct SystemLanguageModelFactory: OnDeviceSessionFactory {
        /// Creates the factory.
        public init() {}

        /// Whether the system model reports that it can read images.
        ///
        /// That needs iOS 27 or later.
        public var supportsVision: Bool {
            if #available(iOS 27.0, macOS 27.0, visionOS 27.0, *) {
                return SystemLanguageModel.default.capabilities.contains(.vision)
            }
            return false
        }

        public func makeSession(
            transcript: OnDeviceTranscript, tools: [ToolDefinition], toolHandler: @escaping OnDeviceToolHandler
        ) -> any OnDeviceSession {
            let bridged = tools.compactMap { definition in
                BridgedTool(definition: definition, handler: toolHandler)
            }
            let session = LanguageModelSession(
                model: .default, tools: bridged, transcript: TranscriptTranslator.translate(transcript, tools: bridged))
            return SystemSession(session: session)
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
        ///
        /// Before iOS 27 the model can't read them, so there are none.
        private static func imageSegments(_ images: [ImageInput]) -> [Transcript.Segment] {
            guard #available(iOS 27.0, macOS 27.0, visionOS 27.0, *) else { return [] }
            return images.compactMap { input in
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
    private struct SystemSession: OnDeviceSession {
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

        /// The framework's stream for the prompt, with its images on iOS 27 and later.
        private func stream(_ prompt: String, images: [ImageInput]) -> LanguageModelSession.ResponseStream<String> {
            if #available(iOS 27.0, macOS 27.0, visionOS 27.0, *), !images.isEmpty {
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

        /// Turns the framework's errors into the provider's typed errors.
        static func map(_ error: any Error) -> any Error {
            if error is CancellationError { return error }
            if let generation = error as? LanguageModelSession.GenerationError {
                switch generation {
                case .exceededContextWindowSize: return ProviderError.contextTooLong
                case .rateLimited: return ProviderError.rateLimited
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
    private struct BridgedTool: Tool {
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
