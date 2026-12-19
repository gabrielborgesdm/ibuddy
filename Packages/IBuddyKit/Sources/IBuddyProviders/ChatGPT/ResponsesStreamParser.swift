internal import Foundation
internal import IBuddyCore

/// Turns the events of a Responses API stream into chat events.
///
/// Events it doesn't know are ignored, so OpenAI can add new ones. A function call is emitted when its item
/// is done, with its arguments parsed, so a model that streams the arguments in pieces still gives one call.
struct ResponsesStreamParser {
    private struct PendingCall {
        var callID: String
        var name: String
        var arguments: String
    }

    private var pending: [String: PendingCall] = [:]
    private(set) var isFinished = false

    /// Reads one event, and returns the chat events it produces.
    ///
    /// Throws a ``ChatGPTAPIError`` when the stream reports a failure, and ``ProviderError/unknown`` when a
    /// function call's arguments aren't valid JSON.
    mutating func consume(_ event: SSEEvent) throws -> [ChatEvent] {
        guard let payload = try? JSONDecoder().decode(JSONValue.self, from: Data(event.data.utf8)) else { return [] }
        let type = payload["type"]?.stringValue ?? event.name ?? ""
        switch type {
        case "response.output_text.delta":
            return Self.text(in: payload)
        case "response.output_item.added":
            startCall(payload["item"])
            return []
        case "response.function_call_arguments.delta":
            appendArguments(payload)
            return []
        case "response.output_item.done":
            guard let item = payload["item"], item["type"]?.stringValue == "function_call" else { return [] }
            return [try finishCall(item)]
        case "response.completed":
            isFinished = true
            return [.finished(Self.usage(in: payload))]
        case "response.failed", "response.incomplete", "error":
            isFinished = true
            throw failure(in: payload, type: type)
        default:
            return []
        }
    }

    private static func text(in payload: JSONValue) -> [ChatEvent] {
        guard let delta = payload["delta"]?.stringValue, !delta.isEmpty else { return [] }
        return [.text(delta)]
    }

    private mutating func appendArguments(_ payload: JSONValue) {
        guard let itemID = payload["item_id"]?.stringValue, let delta = payload["delta"]?.stringValue else { return }
        pending[itemID]?.arguments += delta
    }

    private mutating func startCall(_ item: JSONValue?) {
        guard let item, item["type"]?.stringValue == "function_call", let itemID = item["id"]?.stringValue else {
            return
        }
        pending[itemID] = PendingCall(
            callID: item["call_id"]?.stringValue ?? itemID, name: item["name"]?.stringValue ?? "",
            arguments: item["arguments"]?.stringValue ?? "")
    }

    private static func usage(in payload: JSONValue) -> Usage {
        let usage = payload["response"]?["usage"]
        return Usage(
            inputTokens: usage?["input_tokens"]?.numberValue.map { Int($0) },
            outputTokens: usage?["output_tokens"]?.numberValue.map { Int($0) })
    }

    private func failure(in payload: JSONValue, type: String) -> any Error {
        let code = ChatGPTErrorMapping.code(in: payload)
        if type == "response.incomplete", code == nil { return ProviderError.unknown }
        return ChatGPTAPIError(status: nil, code: code)
    }

    private mutating func finishCall(_ item: JSONValue) throws -> ChatEvent {
        let itemID = item["id"]?.stringValue ?? ""
        let started = pending.removeValue(forKey: itemID)
        let callID = item["call_id"]?.stringValue ?? started?.callID ?? itemID
        let name = item["name"]?.stringValue ?? started?.name ?? ""
        let text = item["arguments"]?.stringValue ?? started?.arguments ?? ""
        let arguments: JSONValue
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            arguments = .object([:])
        } else if let parsed = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) {
            arguments = parsed
        } else {
            throw ProviderError.unknown
        }
        return .toolCall(ToolCall(id: callID, name: name, arguments: arguments))
    }
}
