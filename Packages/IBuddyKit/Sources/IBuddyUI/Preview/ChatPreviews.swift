#if DEBUG
    import IBuddyAgent
    import IBuddyPluginSDK
    import SwiftUI

    #Preview("Chat") {
        let call = ToolCall(id: "1", name: "list_reminders", arguments: .object([:]))
        let card = IBuddyPluginSDK.Attachment(kind: "weather.card", title: "Reminders", summary: "2 reminders")
        let run = ToolRun(
            call: call, toolID: nil, result: ToolResultPayload(callID: "1", name: "list_reminders", content: "{}"),
            attachments: [card], actions: [.openSettings], policy: .initial)
        let runner = PreviewTurnRunner(scripts: [
            [
                .event(.text("Let me look. ")), .event(.toolStarted(call, nil)), .event(.toolFinished(run)),
                .event(.text("You have **two** reminders.")), .event(.finished(.completed)),
            ]
        ])
        let model = ChatModel(conversationID: UUID(), runner: runner)
        model.draft = "what's on my reminders?"
        model.send()
        return ChatView(model: model)
    }

    #Preview("Empty chat") {
        ChatView(model: ChatModel(conversationID: UUID(), runner: PreviewTurnRunner()))
    }

    #Preview("Quick Ask") {
        QuickAskView(model: ChatModel(conversationID: UUID(), runner: PreviewTurnRunner()))
    }
#endif
