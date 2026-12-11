import Foundation
import IBuddyCore
import Synchronization

@testable import IBuddyProviders

/// What a scripted on-device session can do while it "generates".
struct ScriptContext: Sendable {
    let prompt: String
    let tools: [ToolDefinition]
    let toolHandler: OnDeviceToolHandler
    /// Appends `text` to the answer so far and publishes the snapshot.
    let say: @Sendable (String) -> Void

    func callTool(_ name: String, _ arguments: JSONValue = .object([:])) async throws -> String {
        try await toolHandler(name, arguments)
    }
}

/// A fake Foundation Models session whose behavior is a closure.
final class ScriptedSessionFactory: OnDeviceSessionFactory, Sendable {
    struct Made: Sendable {
        let instructions: String
        let tools: [ToolDefinition]
    }

    private let script: @Sendable (ScriptContext) async throws -> Void
    private let state = Mutex<[Made]>([])

    init(script: @escaping @Sendable (ScriptContext) async throws -> Void) {
        self.script = script
    }

    var made: [Made] { state.withLock { $0 } }

    func makeSession(
        instructions: String, tools: [ToolDefinition], toolHandler: @escaping OnDeviceToolHandler
    ) -> any OnDeviceSession {
        state.withLock { $0.append(Made(instructions: instructions, tools: tools)) }
        return Session(script: script, tools: tools, toolHandler: toolHandler)
    }

    private struct Session: OnDeviceSession {
        let script: @Sendable (ScriptContext) async throws -> Void
        let tools: [ToolDefinition]
        let toolHandler: OnDeviceToolHandler

        func respond(to prompt: String) -> AsyncThrowingStream<String, any Error> {
            AsyncThrowingStream { continuation in
                let text = Mutex("")
                let context = ScriptContext(
                    prompt: prompt, tools: tools, toolHandler: toolHandler,
                    say: { fragment in
                        let snapshot = text.withLock { value -> String in
                            value += fragment
                            return value
                        }
                        continuation.yield(snapshot)
                    })
                let task = Task {
                    do {
                        try await script(context)
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    }
}

struct FixedAvailability: OnDeviceAvailabilitySource {
    let value: OnDeviceAvailability
    func current() async -> OnDeviceAvailability { value }
}
