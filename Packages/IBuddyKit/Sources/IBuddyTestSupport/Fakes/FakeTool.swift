internal import Foundation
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
    public let alwaysAllowable: Bool
    public let usesAttachments: Bool
    private let summary: String?
    private let destructiveWhen: @Sendable (JSONValue) -> Bool
    private let handler: @Sendable (JSONValue, ToolContext) async throws -> ToolOutput
    private let confirmationBuilder: (@Sendable (JSONValue, ToolContext) async throws -> ToolConfirmation?)?
    private let recorded = Mutex<[JSONValue]>([])
    private let contexts = Mutex<(summary: [ToolContext], run: [ToolContext])>(([], []))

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
        alwaysAllowable: Bool = true,
        usesAttachments: Bool = false,
        handler: @escaping @Sendable (JSONValue, ToolContext) async throws -> ToolOutput = { _, _ in
            ToolOutput(forModel: .object(["ok": .bool(true)]))
        },
        destructiveWhen: @escaping @Sendable (JSONValue) -> Bool = { _ in false },
        confirmation: (@Sendable (JSONValue, ToolContext) async throws -> ToolConfirmation?)? = nil
    ) {
        self.confirmationBuilder = confirmation
        self.name = name
        self.description = description
        self.parameters = parameters
        self.effect = effect
        self.trust = trust
        self.summary = summary
        self.alwaysAllowable = alwaysAllowable
        self.usesAttachments = usesAttachments
        self.destructiveWhen = destructiveWhen
        self.handler = handler
    }

    public func confirmationSummary(for _: JSONValue, context: ToolContext) -> String? {
        contexts.withLock { $0.summary.append(context) }
        return summary
    }

    /// The confirmation the builder makes, or the plain one from the summary.
    public func confirmation(for arguments: JSONValue, context: ToolContext) async throws -> ToolConfirmation? {
        if let confirmationBuilder {
            contexts.withLock { $0.summary.append(context) }
            return try await confirmationBuilder(arguments, context)
        }
        if let text = confirmationSummary(for: arguments, context: context) { return ToolConfirmation(summary: text) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = (try? encoder.encode(arguments)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "null"
        return ToolConfirmation(summary: "Run \(name) with \(json)")
    }

    public func isDestructive(for arguments: JSONValue) -> Bool { effect == .destructive || destructiveWhen(arguments) }

    /// The contexts the confirmation summary was asked with, in order.
    public var summaryContexts: [ToolContext] { contexts.withLock { $0.summary } }
    /// The contexts the tool ran with, in order.
    public var runContexts: [ToolContext] { contexts.withLock { $0.run } }

    public func run(_ arguments: JSONValue, _ context: ToolContext) async throws -> ToolOutput {
        recorded.withLock { $0.append(arguments) }
        contexts.withLock { $0.run.append(context) }
        return try await handler(arguments, context)
    }

    /// The arguments of every call so far, in order.
    public var calls: [JSONValue] { recorded.withLock { $0 } }
}
