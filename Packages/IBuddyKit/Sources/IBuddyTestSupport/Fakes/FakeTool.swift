public import IBuddyCore
public import IBuddyPluginSDK
internal import Synchronization

/// A tool with configurable metadata and behavior that records its calls.
public final class FakeTool: AssistantTool, Sendable {
    public let name: String
    public let description: String
    public let parameters: JSONSchema
    public let effect: ToolEffect
    public let trust: OutputTrust
    private let summary: String?
    private let handler: @Sendable (JSONValue, ToolContext) async throws -> ToolOutput
    private let recorded = Mutex<[JSONValue]>([])

    /// Creates a fake tool.
    ///
    /// `handler` is what `run` does (by default it returns `{"ok": true}`), and `summary` is the text of its
    /// confirmation (`nil` for the generic one).
    public init(
        name: String = "fake_tool",
        description: String = "A fake tool.",
        parameters: JSONSchema = .object(properties: [:]),
        effect: ToolEffect = .read,
        trust: OutputTrust = .trusted,
        summary: String? = nil,
        handler: @escaping @Sendable (JSONValue, ToolContext) async throws -> ToolOutput = { _, _ in
            ToolOutput(forModel: .object(["ok": .bool(true)]))
        }
    ) {
        self.name = name
        self.description = description
        self.parameters = parameters
        self.effect = effect
        self.trust = trust
        self.summary = summary
        self.handler = handler
    }

    public func confirmationSummary(for _: JSONValue, context _: ToolContext) -> String? { summary }

    public func run(_ arguments: JSONValue, _ context: ToolContext) async throws -> ToolOutput {
        recorded.withLock { $0.append(arguments) }
        return try await handler(arguments, context)
    }

    /// The arguments of every call so far, in order.
    public var calls: [JSONValue] { recorded.withLock { $0 } }
}
