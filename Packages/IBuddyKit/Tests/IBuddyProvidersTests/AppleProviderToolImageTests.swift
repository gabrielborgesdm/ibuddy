import Foundation
import IBuddyCore
import Synchronization
import Testing

@testable import IBuddyProviders

/// The on-device model can't see an image a tool returns, so it is shown the images in a request of its own.
@Suite("AppleFoundationModelProvider tool images")
struct AppleProviderToolImageTests {
    private let turn = UUID()

    private func events(
        _ provider: AppleFoundationModelProvider, _ messages: [ChatMessage]
    ) async throws
        -> [ChatEvent]
    {
        var events: [ChatEvent] = []
        for try await event in provider.stream(ChatRequest(turnID: turn, messages: messages)) {
            events.append(event)
        }
        return events
    }

    private func text(_ events: [ChatEvent]) -> String {
        events.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
    }

    @Test(
        "images of a tool result reach the model in a follow-up and replace what it wrote before them",
        .spec("providers/on-device-model-reads-a-tool-s-image"))
    func followUp() async throws {
        let seen = Mutex<[(prompt: String, images: Int)]>([])
        let toolOutput = Mutex<String?>(nil)
        let factory = ScriptedSessionFactory(supportsVision: true) { context in
            seen.withLock { $0.append((context.prompt, context.images.count)) }
            if context.prompt == TurnBridge.followUpPrompt {
                context.say("It says: passport photo.")
            } else {
                let output = try await context.callTool("read_note")
                toolOutput.withLock { $0 = output }
                context.say("I cannot see any picture.")
            }
        }
        let provider = AppleFoundationModelProvider(
            factory: factory, availabilitySource: FixedAvailability(value: .available))
        let first = try await events(provider, [.user("what does the scan say?")])
        let call = try #require(first.compactMap { if case .toolCall(let call) = $0 { call } else { nil } }.first)
        let image = ImageInput(filename: "scan.jpg", mediaType: "image/jpeg", data: Data([1, 2, 3]))
        let result = ToolResultPayload(
            callID: call.id, name: call.name, content: "{\"title\":\"Visa\"}",
            images: [ToolResultImage(image: image)])

        let second = try await events(
            provider, [.user("what does the scan say?"), .assistant("", toolCalls: [call]), .tool(result)])

        #expect(text(second) == "It says: passport photo.", "Only the answer to the follow-up is shown")
        #expect(seen.withLock { $0.last?.images } == 1)
        #expect(toolOutput.withLock { $0 }?.hasSuffix(TurnBridge.imagesFollowLine) == true)
    }

    private struct ModelRefusedImages: Error {}

    /// A turn whose tool result carries an image, answered by `script` for each request after the first.
    private func imageTurn(
        script: @escaping @Sendable (ScriptContext) async throws -> Void
    ) async throws -> (events: [ChatEvent], seen: [(prompt: String, images: Int)]) {
        let seen = Mutex<[(prompt: String, images: Int)]>([])
        let factory = ScriptedSessionFactory(supportsVision: true) { context in
            seen.withLock { $0.append((context.prompt, context.images.count)) }
            if context.prompt == TurnBridge.followUpPrompt || context.prompt == TurnBridge.withoutImagesPrompt {
                try await script(context)
            } else {
                _ = try await context.callTool("read_note")
                context.say("I cannot see any picture.")
            }
        }
        let provider = AppleFoundationModelProvider(
            factory: factory, availabilitySource: FixedAvailability(value: .available))
        let first = try await events(provider, [.user("what does the scan say?")])
        let call = try #require(first.compactMap { if case .toolCall(let call) = $0 { call } else { nil } }.first)
        let image = ImageInput(filename: "scan.jpg", mediaType: "image/jpeg", data: Data([1, 2, 3]))
        let result = ToolResultPayload(
            callID: call.id, name: call.name, content: "{\"title\":\"Visa\"}", images: [ToolResultImage(image: image)])
        let second = try await events(
            provider, [.user("what does the scan say?"), .assistant("", toolCalls: [call]), .tool(result)])
        return (second, seen.withLock { $0 })
    }

    @Test(
        "when the follow-up with the images fails, the model answers again from the text instead of the turn failing",
        .spec("chat/image-follow-up-fails-on-the-device"))
    func followUpFallsBack() async throws {
        let turn = try await imageTurn { context in
            if context.images.isEmpty {
                context.say("The result says Visa; I could not see the picture.")
            } else {
                throw ModelRefusedImages()
            }
        }

        #expect(text(turn.events) == "The result says Visa; I could not see the picture.")
        let prompts = turn.seen.map(\.prompt)
        #expect(prompts.suffix(2) == [TurnBridge.followUpPrompt, TurnBridge.withoutImagesPrompt])
        #expect(turn.seen.last?.images == 0)
    }

    @Test("when the follow-up had already written some of the answer, that is kept and nothing is asked again")
    func followUpFailsAfterText() async throws {
        let turn = try await imageTurn { context in
            context.say("It says: pass")
            throw ModelRefusedImages()
        }

        #expect(text(turn.events) == "It says: pass")
        #expect(turn.seen.map(\.prompt).contains(TurnBridge.withoutImagesPrompt) == false)
    }

    @Test("a result without images needs no follow-up")
    func noImages() async throws {
        let prompts = Mutex<[String]>([])
        let factory = ScriptedSessionFactory(supportsVision: true) { context in
            prompts.withLock { $0.append(context.prompt) }
            _ = try await context.callTool("read_note")
            context.say("Done.")
        }
        let provider = AppleFoundationModelProvider(
            factory: factory, availabilitySource: FixedAvailability(value: .available))
        let first = try await events(provider, [.user("hi")])
        let call = try #require(first.compactMap { if case .toolCall(let call) = $0 { call } else { nil } }.first)

        let second = try await events(
            provider,
            [
                .user("hi"), .assistant("", toolCalls: [call]),
                .tool(ToolResultPayload(callID: call.id, name: call.name, content: "{}")),
            ])

        #expect(text(second) == "Done.")
        #expect(prompts.withLock { $0 } == ["hi"])
    }
}
