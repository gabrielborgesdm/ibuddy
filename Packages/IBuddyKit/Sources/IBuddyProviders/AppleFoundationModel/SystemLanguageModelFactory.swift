#if canImport(FoundationModels)
    public import FoundationModels
    public import IBuddyCore
    internal import Foundation

    /// Creates sessions on Apple's system language model.
    public struct SystemLanguageModelFactory: OnDeviceSessionFactory {
        /// Creates the factory.
        public init() {}

        public func makeSession(
            instructions: String, tools: [ToolDefinition], toolHandler: @escaping OnDeviceToolHandler
        ) -> any OnDeviceSession {
            let bridged = tools.compactMap { definition in
                BridgedTool(definition: definition, handler: toolHandler)
            }
            let session = LanguageModelSession(
                model: .default, tools: bridged, instructions: instructions.isEmpty ? nil : Instructions(instructions))
            return SystemSession(session: session)
        }
    }

    /// Reads the system model's availability.
    public struct SystemLanguageModelAvailability: OnDeviceAvailabilitySource {
        /// Creates the source.
        public init() {}

        public func current() async -> OnDeviceAvailability {
            switch SystemLanguageModel.default.availability {
            case .available: .available
            case .unavailable(.deviceNotEligible): .deviceNotEligible
            case .unavailable(.appleIntelligenceNotEnabled): .appleIntelligenceNotEnabled
            case .unavailable: .modelNotReady
            }
        }
    }

    /// A Foundation Models session behind the provider's seam.
    private struct SystemSession: OnDeviceSession {
        // SAFETY of Sendable: LanguageModelSession is Sendable and only used from one respond stream at a time.
        let session: LanguageModelSession

        func respond(to prompt: String) -> AsyncThrowingStream<String, any Error> {
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        for try await snapshot in session.streamResponse(to: prompt) {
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
