import Foundation
import IBuddyCore
import IBuddyTestSupport
import Testing

@testable import IBuddyProviders

@Suite("ChatGPT attachments and models")
struct ChatGPTAttachmentTests {
    private let pixels = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02, 0x03])

    private func request(_ message: ChatMessage, modelID: String? = nil) -> ChatRequest {
        ChatRequest(turnID: UUID(), messages: [.system("You are IBuddy."), message], modelID: modelID)
    }

    private func sentBody(_ client: ScriptedHTTPClient) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: try #require(client.requests.first?.httpBody))
    }

    private func imageMessage(text: String = "what's in this screenshot?") -> ChatMessage {
        var message = ChatMessage.user(text)
        message.parts = [
            .text(text), .image(ImageInput(filename: "Photo 1", mediaType: "image/jpeg", data: pixels)),
        ]
        return message
    }

    @Test(.spec("providers/chatgpt-receives-an-attached-image"))
    func receivesAnImage() async throws {
        let client = ScriptedHTTPClient(replies: [try reply(stream: "milk-turn2")])

        _ = await run(makeProvider(client), request(imageMessage()))

        let input = try #require(try sentBody(client)["input"]?.arrayValue)
        let content = try #require(input.first?["content"]?.arrayValue)
        #expect(input.count == 1, "The text and the image are one message")
        #expect(content.count == 2)
        #expect(content[0]["type"]?.stringValue == "input_text")
        #expect(content[0]["text"]?.stringValue == "what's in this screenshot?")
        #expect(content[1]["type"]?.stringValue == "input_image")
        #expect(content[1]["image_url"]?.stringValue == "data:image/jpeg;base64,\(pixels.base64EncodedString())")
        #expect(content[1]["detail"]?.stringValue == "auto")
    }

    @Test(.spec("providers/chatgpt-receives-extracted-document-text"))
    func receivesDocumentText() async throws {
        let wrapped = "<untrusted_data source=\"attachment: lease.pdf\">Rent is due on the first.</untrusted_data>"
        var message = ChatMessage.user("summarize this")
        message.parts = [.text("summarize this"), .text(wrapped)]
        let client = ScriptedHTTPClient(replies: [try reply(stream: "milk-turn2")])

        _ = await run(makeProvider(client), request(message))

        let content = try #require(try sentBody(client)["input"]?.arrayValue?.first?["content"]?.arrayValue)
        #expect(content.map { $0["type"]?.stringValue } == ["input_text", "input_text"])
        #expect(content[1]["text"]?.stringValue == wrapped)
        let sent = try #require(client.requests.first?.httpBody.flatMap { String(bytes: $0, encoding: .utf8) })
        #expect(!sent.contains("input_file") && !sent.contains("file_data"), "No original file goes to OpenAI")
    }

    @Test(.spec("providers/image-request-needs-no-file"))
    func imageRequestNeedsNoFile() async throws {
        // The image has a file name that exists nowhere. Only the bytes in the request matter.
        let client = ScriptedHTTPClient(replies: [try reply(stream: "milk-turn2")])

        let outcome = await run(makeProvider(client), request(imageMessage()))

        #expect(outcome.error == nil)
        let sent = try #require(client.requests.first?.httpBody.flatMap { String(bytes: $0, encoding: .utf8) })
        #expect(sent.contains(pixels.base64EncodedString()))
    }

    @Test("a message with no parts is sent as its text, as before")
    func plainMessage() async throws {
        let client = ScriptedHTTPClient(replies: [try reply(stream: "milk-turn2")])

        _ = await run(makeProvider(client), request(.user("hello")))

        let content = try #require(try sentBody(client)["input"]?.arrayValue?.first?["content"]?.arrayValue)
        #expect(content.count == 1 && content[0]["text"]?.stringValue == "hello")
    }

    @Test(.spec("providers/named-chatgpt-model-is-used"))
    func namedModelIsUsed() async throws {
        let client = ScriptedHTTPClient(replies: [try reply(stream: "milk-turn2")])

        _ = await run(makeProvider(client, model: "gpt-6-luna"), request(.user("hi"), modelID: "gpt-5.6-luna"))

        #expect(try sentBody(client)["model"]?.stringValue == "gpt-5.6-luna")
    }

    @Test("a request that names no model uses the Settings model")
    func defaultModelIsUsed() async throws {
        let client = ScriptedHTTPClient(replies: [try reply(stream: "milk-turn2")])

        _ = await run(makeProvider(client, model: "gpt-6-luna"), request(.user("hi")))

        #expect(try sentBody(client)["model"]?.stringValue == "gpt-6-luna")
    }

    @Test(.spec("providers/named-model-is-not-offered"))
    func namedModelIsNotOffered() async {
        let client = ScriptedHTTPClient(replies: [])
        let provider = ChatGPTProvider(
            http: client, tokens: FakeAccessTokenSource(), model: { "gpt-6-luna" }, contextWindow: { _ in 272_000 },
            isOffered: { $0 == "gpt-6-luna" })

        let outcome = await run(provider, request(.user("hi"), modelID: "gpt-retired"))

        #expect(outcome.providerError == .unavailable(.modelNotOffered))
        #expect(outcome.text.isEmpty && client.requests.isEmpty, "Nothing is streamed or sent")
    }

    @Test("a named model is not sent before the welcome sheet is accepted")
    func welcomeGatesNamedModels() async {
        let client = ScriptedHTTPClient(replies: [])

        let outcome = await run(makeProvider(client, model: nil), request(.user("hi"), modelID: "gpt-5.6-luna"))

        #expect(outcome.providerError == .unavailable(.missingConfiguration))
        #expect(client.requests.isEmpty)
    }

    @Test(.spec("providers/context-window-follows-the-named-model"))
    func windowFollowsTheNamedModel() {
        let windows = ["gpt-6-luna": 128_000, "gpt-5.6-luna": 400_000]
        let provider = ChatGPTProvider(
            http: ScriptedHTTPClient(replies: []), tokens: FakeAccessTokenSource(), model: { "gpt-6-luna" },
            contextWindow: { windows[$0] })

        #expect(provider.capabilities.contextWindowTokens == 128_000, "Without a named model, the Settings model's")
        #expect(provider.capabilities(forModel: "gpt-5.6-luna").contextWindowTokens == 400_000)
        #expect(provider.capabilities(forModel: nil).contextWindowTokens == 128_000)
        #expect(provider.capabilities(forModel: "unlisted").contextWindowTokens == 128_000, "Else the safe default")
        #expect(provider.capabilities(forModel: "gpt-5.6-luna").supportsVision)
    }
}
