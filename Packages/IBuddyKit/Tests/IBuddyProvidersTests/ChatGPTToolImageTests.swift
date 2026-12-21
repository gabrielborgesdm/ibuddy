import Foundation
import IBuddyCore
import Testing

@testable import IBuddyProviders

@Suite("ChatGPT tool result images")
struct ChatGPTToolImageTests {
    private let pixels = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01])

    private func body(_ tool: ToolResultPayload) throws -> JSONValue {
        let call = ToolCall(id: "c1", name: "read_note", arguments: .object([:]))
        let request = ChatRequest(
            turnID: UUID(),
            messages: [.user("what is in the note?"), .assistant("", toolCalls: [call]), .tool(tool)], modelID: nil)
        return try JSONDecoder().decode(
            JSONValue.self, from: ResponsesMapping.body(for: request, model: "gpt-test"))
    }

    @Test("a tool result with images is sent as text and image parts", .spec("providers/chatgpt-reads-a-tool-s-image"))
    func imagesGoAsParts() throws {
        let payload = ToolResultPayload(
            callID: "c1", name: "read_note", content: "{\"title\":\"Visa\"}",
            images: [
                ToolResultImage(image: ImageInput(filename: "a.jpg", mediaType: "image/jpeg", data: pixels))
            ])

        let input = try #require(try body(payload)["input"]?.arrayValue)

        let output = try #require(input.last?["output"]?.arrayValue)
        #expect(input.last?["type"]?.stringValue == "function_call_output")
        #expect(input.last?["call_id"]?.stringValue == "c1")
        #expect(output.count == 2)
        #expect(output[0]["type"]?.stringValue == "input_text")
        #expect(output[0]["text"]?.stringValue == "{\"title\":\"Visa\"}")
        #expect(output[1]["type"]?.stringValue == "input_image")
        #expect(output[1]["image_url"]?.stringValue == "data:image/jpeg;base64,\(pixels.base64EncodedString())")
    }

    @Test("a tool result without images stays a string")
    func plainResult() throws {
        let input = try #require(
            try body(ToolResultPayload(callID: "c1", name: "read_note", content: "{}"))["input"]?.arrayValue)

        #expect(input.last?["output"]?.stringValue == "{}")
    }
}
