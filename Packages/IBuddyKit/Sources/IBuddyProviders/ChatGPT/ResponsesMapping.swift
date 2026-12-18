internal import Foundation
internal import IBuddyCore

/// Builds the body of a Responses API request from the agent's request.
///
/// ChatGPT's plan usage accepts a small part of the API: the system text goes in `instructions`, the
/// history is `input` items, tools are functions, and the response is always streamed and never stored.
/// None of the sampling or bookkeeping fields are sent, because plan usage refuses them.
enum ResponsesMapping {
    /// The JSON body for `request`, for the model `model`.
    static func body(for request: ChatRequest, model: String) throws -> Data {
        var instructions: [String] = []
        var input: [JSONValue] = []
        for message in request.messages {
            switch message.role {
            case .system:
                instructions.append(message.content)
            case .user:
                input.append(item(role: "user", type: "input_text", text: message.content))
            case .assistant:
                if !message.content.isEmpty {
                    input.append(item(role: "assistant", type: "output_text", text: message.content))
                }
                for call in message.toolCalls {
                    input.append(
                        .object([
                            "type": .string("function_call"), "call_id": .string(call.id), "name": .string(call.name),
                            "arguments": .string(try json(call.arguments)),
                        ]))
                }
            case .tool:
                guard let result = message.toolResult else { continue }
                input.append(
                    .object([
                        "type": .string("function_call_output"), "call_id": .string(result.callID),
                        "output": .string(result.content),
                    ]))
            }
        }
        var body: [String: JSONValue] = [
            "model": .string(model), "store": .bool(false), "stream": .bool(true), "input": .array(input),
        ]
        if !instructions.isEmpty { body["instructions"] = .string(instructions.joined(separator: "\n\n")) }
        if !request.tools.isEmpty {
            body["tools"] = .array(
                try request.tools.map { tool in
                    .object([
                        "type": .string("function"), "name": .string(tool.name),
                        "description": .string(tool.description),
                        "parameters": try JSONDecoder().decode(
                            JSONValue.self, from: JSONEncoder().encode(tool.parameters)),
                    ])
                })
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(JSONValue.object(body))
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
