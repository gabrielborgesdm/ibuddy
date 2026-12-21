internal import Foundation
internal import IBuddyCore

/// Builds the body of a Responses API request from the agent's request.
///
/// ChatGPT's plan usage accepts a small part of the API: the system text goes in `instructions`, the
/// history is `input` items, tools are functions, and the response is always streamed and never stored.
/// None of the sampling or bookkeeping fields are sent, because plan usage refuses them.
///
/// When the request allows it, the hosted web search tool is offered after the functions. No `tool_choice` is
/// sent, so the model decides whether to search.
enum ResponsesMapping {
    /// The JSON body for `request`, for the model `model`.
    ///
    /// - Parameters:
    ///   - request: The conversation, tools and options to send.
    ///   - model: The model's slug.
    ///   - withoutWebSearch: Leaves web search out even when the request allows it, for the resend after OpenAI
    ///     refused it.
    /// - Returns: The encoded JSON body.
    /// - Throws: An encoding error.
    static func body(for request: ChatRequest, model: String, withoutWebSearch: Bool = false) throws -> Data {
        var instructions: [String] = []
        var input: [JSONValue] = []
        for message in request.messages {
            if message.role == .system {
                instructions.append(message.content)
            } else {
                input += try items(for: message)
            }
        }
        var body: [String: JSONValue] = [
            "model": .string(model), "store": .bool(false), "stream": .bool(true), "input": .array(input),
        ]
        if !instructions.isEmpty { body["instructions"] = .string(instructions.joined(separator: "\n\n")) }
        var tools = try request.tools.map(function(for:))
        if request.webSearch && !withoutWebSearch { tools.append(.object(["type": .string("web_search")])) }
        if !tools.isEmpty { body["tools"] = .array(tools) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(JSONValue.object(body))
    }

    /// The `input` items for one message of the history.
    ///
    /// A system message has none: it goes in `instructions`.
    private static func items(for message: ChatMessage) throws -> [JSONValue] {
        switch message.role {
        case .system:
            return []
        case .user:
            guard !message.parts.isEmpty else {
                return [item(role: "user", type: "input_text", text: message.content)]
            }
            // The parts are the whole message, in order. `content` is only the user's own text.
            return [.object(["role": .string("user"), "content": .array(message.parts.map(content(of:)))])]
        case .assistant:
            var items: [JSONValue] = []
            if !message.content.isEmpty {
                items.append(item(role: "assistant", type: "output_text", text: message.content))
            }
            for call in message.toolCalls {
                items.append(
                    .object([
                        "type": .string("function_call"), "call_id": .string(call.id), "name": .string(call.name),
                        "arguments": .string(try json(call.arguments)),
                    ]))
            }
            return items
        case .tool:
            guard let result = message.toolResult else { return [] }
            // With images the output is a list of parts: the text first, then each picture.
            let output: JSONValue =
                result.images.isEmpty
                ? .string(result.content)
                : .array(
                    [.object(["type": .string("input_text"), "text": .string(result.content)])]
                        + result.images.map { content(of: .image($0.image)) })
            return [
                .object([
                    "type": .string("function_call_output"), "call_id": .string(result.callID), "output": output,
                ])
            ]
        }
    }

    private static func function(for tool: ToolDefinition) throws -> JSONValue {
        .object([
            "type": .string("function"), "name": .string(tool.name), "description": .string(tool.description),
            "parameters": try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(tool.parameters)),
        ])
    }

    private static func content(of part: MessagePart) -> JSONValue {
        switch part {
        case .text(let text):
            .object(["type": .string("input_text"), "text": .string(text)])
        case .image(let image):
            .object([
                "type": .string("input_image"),
                "image_url": .string("data:\(image.mediaType);base64,\(image.data.base64EncodedString())"),
                "detail": .string("auto"),
            ])
        }
    }

    private static func item(role: String, type: String, text: String) -> JSONValue {
        .object(["role": .string(role), "content": .array([.object(["type": .string(type), "text": .string(text)])])])
    }

    /// The arguments as the compact JSON text the API expects.
    private static func json(_ value: JSONValue) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (String(bytes: try encoder.encode(value), encoding: .utf8) ?? "")
    }
}
