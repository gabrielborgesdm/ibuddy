import Foundation
import IBuddyCore
import Synchronization

@testable import IBuddyProviders

/// What a scripted on-device session can do while it "generates".
struct ScriptContext: Sendable {
    let prompt: String
    /// The images that came with the prompt.
    var images: [ImageInput] = []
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
        let transcript: OnDeviceTranscript
        let tools: [ToolDefinition]
    }

    private let script: @Sendable (ScriptContext) async throws -> Void
    private let state = Mutex<[Made]>([])

    let supportsVision: Bool

    init(supportsVision: Bool = false, script: @escaping @Sendable (ScriptContext) async throws -> Void) {
        self.supportsVision = supportsVision
        self.script = script
    }

    var made: [Made] { state.withLock { $0 } }

    func makeSession(
        transcript: OnDeviceTranscript, tools: [ToolDefinition], toolHandler: @escaping OnDeviceToolHandler
    ) -> any OnDeviceSession {
        state.withLock { $0.append(Made(transcript: transcript, tools: tools)) }
        return Session(script: script, tools: tools, toolHandler: toolHandler)
    }

    private struct Session: OnDeviceSession {
        let script: @Sendable (ScriptContext) async throws -> Void
        let tools: [ToolDefinition]
        let toolHandler: OnDeviceToolHandler

        func respond(to prompt: String) -> AsyncThrowingStream<String, any Error> {
            respond(to: prompt, images: [])
        }

        func respond(to prompt: String, images: [ImageInput]) -> AsyncThrowingStream<String, any Error> {
            AsyncThrowingStream { continuation in
                let text = Mutex("")
                let context = ScriptContext(
                    prompt: prompt, images: images, tools: tools, toolHandler: toolHandler,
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
