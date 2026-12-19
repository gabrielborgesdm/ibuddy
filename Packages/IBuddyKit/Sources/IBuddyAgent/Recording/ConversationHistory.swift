internal import Foundation
internal import IBuddyCore
internal import IBuddyPluginSDK
internal import IBuddyServices

/// Turns what a conversation saved back into the messages a model is sent.
enum ConversationHistory {
    /// The model-facing messages for `stored`, in order.
    ///
    /// A tool call and its result are saved as one `.tool` message, so the call is put back on the assistant
    /// message that came before it. A failed answer is left out. An answer that was stopped or handed off
    /// is kept, because the user saw it.
    static func messages(from stored: [StoredMessage]) -> [ChatMessage] {
        var result: [ChatMessage] = []
        var index = 0
        while index < stored.count {
            let message = stored[index]
            index += 1
            switch message.role {
            case .system: continue
            case .user:
                // A message with attachments counts as untrusted, which `ChatMessage.policy` says.
                let user = ChatMessage.user(message.content, attachments: message.inputAttachments)
                result.append(user.labelled(by: policy(of: [message]).combining(user.policy)))
            case .assistant:
                guard message.status != .failed, !message.content.isEmpty else { continue }
                let tools = toolGroup(in: stored, from: &index)
                result.append(
                    .assistant(message.content, toolCalls: tools.map(call(for:))).labelled(by: policy(of: [message])))
                result.append(contentsOf: tools.map { .tool(payload(for: $0)).labelled(by: policy(of: [$0])) })
            case .tool:
                index -= 1
                let tools = toolGroup(in: stored, from: &index)
                result.append(.assistant("", toolCalls: tools.map(call(for:))).labelled(by: policy(of: tools)))
                result.append(contentsOf: tools.map { .tool(payload(for: $0)).labelled(by: policy(of: [$0])) })
            }
        }
        return result
    }

    /// Takes the run of `.tool` messages starting at `index`.
    private static func toolGroup(in stored: [StoredMessage], from index: inout Int) -> [StoredMessage] {
        var group: [StoredMessage] = []
        while index < stored.count, stored[index].role == .tool {
            group.append(stored[index])
            index += 1
        }
        return group
    }

    /// The strictest labels saved with `messages`.
    private static func policy(of messages: [StoredMessage]) -> EffectivePolicy {
        messages.reduce(.initial) {
            $0.combining(
                EffectivePolicy(
                    trust: $1.containsUntrusted ? .untrusted : .trusted, cloudAllowed: $1.cloudAllowed,
                    restrictedBy: $1.restrictedBy))
        }
    }

    private static func call(for message: StoredMessage) -> ToolCall {
        let arguments =
            message.toolArguments
            .flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) } ?? .object([:])
        return ToolCall(id: callID(of: message), name: message.toolName ?? "", arguments: arguments)
    }

    private static func payload(for message: StoredMessage) -> ToolResultPayload {
        ToolResultPayload(
            callID: callID(of: message), name: message.toolName ?? "", content: message.content,
            isError: message.toolIsError)
    }

    private static func callID(of message: StoredMessage) -> String {
        message.toolCallID ?? "call-\(message.sequence)"
    }
}

/// Makes a conversation title from the first message.
enum ConversationTitle {
    /// A title for a message that has no text: its first document's name, or its photos.
    static func make(fromAttachments attachments: [InputAttachment]) -> String? {
        if let first = attachments.first(where: { $0.kind == .document }) {
            return AttachmentTitle.document(first.filename, others: attachments.count - 1)
        }
        let photos = attachments.filter { $0.kind == .image }.count
        return photos > 0 ? AttachmentTitle.photos(photos) : nil
    }

    static let maximumLength = 40

    /// A short title: the first line, tidied, cut at a word boundary if it is long.
    static func make(from text: String) -> String? {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        let words = line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !words.isEmpty else { return nil }
        var title = words
        if title.count > maximumLength {
            let cut = String(title.prefix(maximumLength))
            title = (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? cut) + "…"
        }
        return title.prefix(1).uppercased() + title.dropFirst()
    }
}
