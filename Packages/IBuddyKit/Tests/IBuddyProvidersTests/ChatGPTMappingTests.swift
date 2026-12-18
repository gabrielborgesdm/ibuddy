import Foundation
import IBuddyCore
import IBuddyTestSupport
import Testing

@testable import IBuddyProviders

@Suite("Server-sent events")
struct SSEParserTests {
    private func events(_ lines: [String]) -> [SSEEvent] {
        var parser = SSEParser()
        var result = lines.compactMap { parser.feed($0) }
        if let last = parser.finish() { result.append(last) }
        return result
    }

    @Test("data lines are joined, the event name is kept, comments are skipped, and CRLF is handled")
    func parsesEvents() {
        let result = events([
            ": keep-alive", "event: response.created\r", "data: {\"a\":1,\r", "data: \"b\":2}\r", "\r",
            "data: plain", "", "id: 7", "retry: 5", "",
        ])
        #expect(
            result == [
                SSEEvent(name: "response.created", data: "{\"a\":1,\n\"b\":2}"), SSEEvent(name: nil, data: "plain"),
            ])
    }

    @Test("an event with no closing blank line is returned at the end, and a blank line alone is nothing")
    func endOfStream() {
        #expect(events(["", "", "event: x", "data: tail"]) == [SSEEvent(name: "x", data: "tail")])
        #expect(events(["event: only-a-name", ""]).isEmpty)
    }

    @Test("a field with no colon, and a value with no space after the colon")
    func looseFields() {
        #expect(events(["data", ""]) == [SSEEvent(name: nil, data: "")])
        #expect(events(["data:x", ""]) == [SSEEvent(name: nil, data: "x")])
    }
}

@Suite("Responses request mapping")
struct ResponsesMappingTests {
    private func body(_ request: ChatRequest, model: String = "gpt-6-luna") throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: ResponsesMapping.body(for: request, model: model))
    }

    @Test(.spec("providers/system-message-becomes-the-instructions"))
    func systemMessageBecomesTheInstructions() throws {
        let request = ChatRequest(
            turnID: UUID(),
            messages: [
                .system("You are IBuddy."), .user("Hi"), .assistant("Hello"), .system("Be brief."), .user("Again"),
            ])

        let json = try body(request)

        #expect(
            json["instructions"]?.stringValue == "You are IBuddy.\n\nBe brief.", "A later system message is appended")
        let input = try #require(json["input"]?.arrayValue)
        #expect(input.count == 3, "Only user and assistant items remain")
        #expect(input.compactMap { $0["role"]?.stringValue } == ["user", "assistant", "user"])
        #expect(input[0]["content"]?.arrayValue?.first?["type"]?.stringValue == "input_text")
        #expect(input[1]["content"]?.arrayValue?.first?["type"]?.stringValue == "output_text")
    }

    @Test(.spec("providers/function-results-go-back-to-chatgpt"))
    func functionResultsGoBackToChatGPT() throws {
        let call = ToolCall(id: "call_1", name: "create_reminder", arguments: .object(["title": .string("Buy milk")]))
        let request = ChatRequest(
            turnID: UUID(),
            messages: [
                .user("Remind me"), .assistant("", toolCalls: [call]),
                .tool(ToolResultPayload(callID: "call_1", name: "create_reminder", content: #"{"ok":true}"#)),
            ], tools: [reminderTool])

        let input = try #require(try body(request)["input"]?.arrayValue)

        #expect(input.count == 3, "An assistant message with no text adds no text item")
        #expect(input[1]["type"]?.stringValue == "function_call")
        #expect(input[1]["call_id"]?.stringValue == "call_1")
        #expect(input[1]["name"]?.stringValue == "create_reminder")
        #expect(input[1]["arguments"]?.stringValue == #"{"title":"Buy milk"}"#, "The arguments are a JSON string")
        #expect(input[2]["type"]?.stringValue == "function_call_output")
        #expect(input[2]["call_id"]?.stringValue == "call_1")
        #expect(input[2]["output"]?.stringValue == #"{"ok":true}"#)
    }

    @Test("an assistant message with two calls becomes two function_call items, then their outputs in order")
    func severalCalls() throws {
        let first = ToolCall(id: "c1", name: "create_reminder", arguments: .object([:]))
        let second = ToolCall(id: "c2", name: "create_reminder", arguments: .object([:]))
        let request = ChatRequest(
            turnID: UUID(),
            messages: [
                .user("Two reminders"), .assistant("Adding both.", toolCalls: [first, second]),
                .tool(ToolResultPayload(callID: "c1", name: "create_reminder", content: "one")),
                .tool(ToolResultPayload(callID: "c2", name: "create_reminder", content: "two")),
            ])

        let input = try #require(try body(request)["input"]?.arrayValue)

        #expect(
            input.map { $0["type"]?.stringValue ?? $0["role"]?.stringValue ?? "?" }
                == [
                    "user", "assistant", "function_call", "function_call", "function_call_output",
                    "function_call_output",
                ])
        #expect(input.compactMap { $0["call_id"]?.stringValue } == ["c1", "c2", "c1", "c2"])
    }

    @Test("the request carries only the fields plan usage accepts")
    func noForbiddenFields() throws {
        let json = try body(userRequest())

        #expect(json["store"]?.boolValue == false)
        #expect(json["stream"]?.boolValue == true)
        #expect(json["model"]?.stringValue == "gpt-6-luna")
        #expect(json["tools"]?.arrayValue?.first?["type"]?.stringValue == "function")
        let allowed: Set = ["model", "store", "stream", "input", "tools", "instructions"]
        let sent = Set((json.objectValue ?? [:]).keys)
        #expect(sent.isSubset(of: allowed), "Only allowed fields are sent")
        for forbidden in [
            "temperature", "top_p", "max_output_tokens", "metadata", "prompt", "user", "previous_response_id",
            "truncation", "tool_choice", "parallel_tool_calls", "include", "reasoning",
        ] {
            #expect(json[forbidden] == nil, "\(forbidden) is not sent")
        }
        let none = try body(ChatRequest(turnID: UUID(), messages: [.user("Hi")]))
        #expect(none["tools"] == nil, "No tools means no tools field")
        #expect(none["instructions"] == nil)
    }

    @Test("a request built for the recorded conversation matches what OpenAI accepted")
    func matchesTheRecordedRequest() throws {
        let recorded = try JSONDecoder().decode(JSONValue.self, from: ChatGPTFixtures.data("milk-turn1.request.json"))
        let request = ChatRequest(
            turnID: UUID(),
            messages: [
                .system("You are IBuddy, a concise assistant. Use the tools you are given."),
                .user("Remind me to buy milk tomorrow at 9."),
            ],
            tools: [
                ToolDefinition(
                    name: "create_reminder", description: "Create a reminder for the user.",
                    parameters: .object(
                        properties: ["title": .string(), "due": .string(description: "ISO 8601 date and time")],
                        required: ["title"]))
            ])

        #expect(try body(request) == recorded)
    }
}
