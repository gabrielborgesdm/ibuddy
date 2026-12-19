internal import Foundation
internal import IBuddyCore

/// Turns the events of a Responses API stream into chat events.
///
/// Events it doesn't know are ignored, so OpenAI can add new ones. A function call is emitted when its item
/// is done, with its arguments parsed, so a model that streams the arguments in pieces still gives one call.
///
/// A web search item opening and closing becomes a search event, with the query once it is known. Each page the
/// answer cites becomes one citation, the first time it is cited, whether the stream announces it on its own or
/// only in the finished message.
struct ResponsesStreamParser {
    private struct PendingCall {
        var callID: String
        var name: String
        var arguments: String
    }

    private var pending: [String: PendingCall] = [:]
    private var cited: Set<String> = []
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
            return itemAdded(payload["item"])
        case "response.output_text.annotation.added":
            return citations(in: [payload["annotation"]].compactMap { $0 })
        case "response.function_call_arguments.delta":
            appendArguments(payload)
            return []
        case "response.output_item.done":
            return try itemDone(payload["item"])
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

    /// An output item opening: a web search starts, or a function call begins collecting its arguments.
    private mutating func itemAdded(_ item: JSONValue?) -> [ChatEvent] {
        if item?["type"]?.stringValue == "web_search_call" { return [.webSearch(.started)] }
        startCall(item)
        return []
    }

    /// An output item finishing: a function call, a search with its query, or a message with its citations.
    private mutating func itemDone(_ item: JSONValue?) throws -> [ChatEvent] {
        guard let item else { return [] }
        switch item["type"]?.stringValue {
        case "function_call": return [try finishCall(item)]
        case "web_search_call": return [.webSearch(.finished(query: item["action"]?["query"]?.stringValue))]
        case "message": return citations(in: Self.annotations(of: item))
        default: return []
        }
    }

    /// The citations among `annotations` that haven't been reported yet in this response.
    private mutating func citations(in annotations: [JSONValue]) -> [ChatEvent] {
        annotations.compactMap { annotation in
            guard annotation["type"]?.stringValue == "url_citation", let address = annotation["url"]?.stringValue,
                let url = URL(string: address),
                let citation = WebCitation(url: url, title: annotation["title"]?.stringValue ?? ""),
                cited.insert(citation.pageKey).inserted
            else { return nil }
            return .citation(citation)
        }
    }

    /// Every annotation on the text parts of a finished message item.
    private static func annotations(of item: JSONValue) -> [JSONValue] {
        guard case .array(let parts)? = item["content"] else { return [] }
        return parts.flatMap { part -> [JSONValue] in
            guard case .array(let annotations)? = part["annotations"] else { return [] }
            return annotations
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
        return ChatGPTAPIError(status: nil, code: code, param: ChatGPTErrorMapping.param(in: payload))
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
