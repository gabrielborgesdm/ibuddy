#if DEBUG
    import IBuddyAgent
    import IBuddyCore
    import IBuddyPluginSDK
    import IBuddyServices
    import SwiftUI

    private func reminderRun() -> (call: ToolCall, run: ToolRun) {
        let call = ToolCall(id: "1", name: "list_reminders", arguments: .object([:]))
        let card = IBuddyPluginSDK.Attachment(kind: "weather.card", title: "Reminders", summary: "2 reminders")
        let run = ToolRun(
            call: call, toolID: nil, result: ToolResultPayload(callID: "1", name: "list_reminders", content: "{}"),
            attachments: [card], actions: [.openSettings], policy: .initial)
        return (call, run)
    }

    #Preview("Chat: thinking, tool, streaming, done") {
        let (call, run) = reminderRun()
        let runner = PreviewTurnRunner(scripts: [
            [
                .event(.providerChanged(.appleOnDevice)),
                .event(.answeringModel(ModelChoice(providerID: ProviderID.appleOnDevice.rawValue))),
                .pause(.seconds(2)), .event(.text("Let me look. ")), .event(.toolStarted(call, nil)),
                .event(.toolStatus("Checking Reminders…")), .pause(.seconds(2)), .event(.toolFinished(run)),
                .pause(.seconds(1)), .event(.text("You have **two** reminders:\n\n- Buy milk\n- Call the bank")),
                .pause(.seconds(2)), .event(.finished(.completed)),
            ]
        ])
        let model = ChatModel(conversationID: UUID(), runner: runner)
        model.draft = "what's on my reminders?"
        model.send()
        return ChatView(model: model)
    }

    #Preview("Chat: a saved conversation") {
        let items: [ChatItem] = [
            ChatItem(
                content: .user(
                    "What's in this screenshot, and what does the lease say about pets?",
                    attachments: [
                        InputAttachment(
                            filename: "Photo 1", typeIdentifier: "public.jpeg", kind: .image, storagePath: "x/a.jpg",
                            byteCount: 1_200_000),
                        InputAttachment(
                            filename: "lease.pdf", typeIdentifier: "com.adobe.pdf", kind: .document,
                            storagePath: "x/b.pdf", byteCount: 2_300_000,
                            extraction: ExtractionSummary(unitCount: 12, unit: .pages, characters: 20_000)),
                    ])),
            ChatItem(
                content: .truncation(
                    TruncationNotice(
                        files: [.init(filename: "lease.pdf", includedCharacters: 3_200, totalCharacters: 20_000)],
                        largerModelName: "GPT-5"))),
            ChatItem(
                content: .assistant(
                    "The screenshot shows a settings page. The lease allows **small pets** with a deposit.\n\n```swift\nlet pets = [\"cat\"]\n```"
                ),
                model: ModelChoice(providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-5", displayName: "GPT-5")),
            ChatItem(content: .user("Thanks")),
            ChatItem(content: .assistant("Partial answer, then stopped"), state: .stopped),
        ]
        return ChatView(model: ChatModel(conversationID: UUID(), runner: PreviewTurnRunner(), history: items))
    }

    #Preview("Chat: the new stop cards") {
        let blind = ProviderStop(
            providerID: .appleOnDevice, providerName: "Apple Intelligence", reason: .cannotReadImages,
            offer: ProviderOffer(id: .chatGPT, displayName: "ChatGPT", isOnDevice: false))
        let none = ProviderStop(
            providerID: .appleOnDevice, providerName: "Apple Intelligence", reason: .noModelCanReadImages)
        let tooMany = ProviderStop(
            providerID: .appleOnDevice, providerName: "Apple Intelligence", reason: .tooManyImages(limit: 3),
            offer: ProviderOffer(id: .chatGPT, displayName: "ChatGPT", isOnDevice: false))
        let items = [blind, none, tooMany].map { ChatItem(content: .stop(.init(stop: $0))) }
        return ChatView(model: ChatModel(conversationID: UUID(), runner: PreviewTurnRunner(), history: items))
    }

    #Preview("Empty chat") {
        ChatView(model: ChatModel(conversationID: UUID(), runner: PreviewTurnRunner()))
    }
#endif
