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

    private func previewCitation(_ address: String, _ title: String) -> WebCitation {
        guard let url = URL(string: address), let citation = WebCitation(url: url, title: title) else {
            preconditionFailure("A preview citation is a valid web address")
        }
        return citation
    }

    private let appleNews = previewCitation(
        "https://www.apple.com/newsroom/2026/12/ios-27-3/?utm_source=openai",
        "Apple expands Siri AI to be even more helpful with 27.3 software updates - Apple")
    private let appleSupport = previewCitation("https://support.apple.com/en-us/122868?utm_source=openai", "")
    private let chatGPT = ModelChoice(
        providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-6-luna", displayName: "GPT-6 Luna")

    #Preview("Chat: a web search, then a cited answer") {
        let runner = PreviewTurnRunner(scripts: [
            [
                .event(.providerChanged(.chatGPT)), .event(.answeringModel(chatGPT)), .pause(.seconds(1)),
                .event(.policyChanged(EffectivePolicy(trust: .untrusted, cloudAllowed: true))),
                .event(.toolStatus(ToolStatusText.searchingWeb)), .pause(.seconds(3)),
                .event(.text("The latest released version is **iOS 27.3**. ")),
                .event(.text("([apple.com](\(appleNews.url.absoluteString)))")), .event(.citation(appleNews)),
                .pause(.seconds(1)), .event(.text(" It also fixes Mail ")),
                .event(.text("([support.apple.com](\(appleSupport.url.absoluteString))).")),
                .event(.citation(appleSupport)), .event(.finished(.completed)),
            ]
        ])
        let model = ChatModel(conversationID: UUID(), runner: runner)
        model.draft = "What's the latest iOS version?"
        model.send()
        return ChatView(model: model)
    }

    #Preview("Chat: a search after the first words") {
        let runner = PreviewTurnRunner(scripts: [
            [
                .event(.providerChanged(.chatGPT)), .event(.answeringModel(chatGPT)),
                .event(.text("Let me check the latest version. ")), .pause(.seconds(1)),
                .event(.policyChanged(EffectivePolicy(trust: .untrusted, cloudAllowed: true))),
                .event(.toolStatus(ToolStatusText.searchingWeb)), .pause(.seconds(3)),
                .event(.text("It's **iOS 27.3**. ([apple.com](\(appleNews.url.absoluteString)))")),
                .event(.citation(appleNews)), .event(.finished(.completed)),
            ]
        ])
        let model = ChatModel(conversationID: UUID(), runner: runner)
        model.draft = "Is my iPhone up to date?"
        model.send()
        return ChatView(model: model)
    }

    #Preview("Chat: saved answers with sources, one stopped") {
        var answer = ChatItem(
            content: .assistant(
                "The latest released version is **iOS 27.3**. ([apple.com](\(appleNews.url.absoluteString)))"),
            model: chatGPT)
        answer.sources = [appleNews, appleSupport]
        var stopped = ChatItem(
            content: .assistant("It adds new Siri features ([apple.com](\(appleNews.url.absoluteString))) and"),
            state: .stopped, model: chatGPT)
        stopped.sources = [appleNews]
        let items = [
            ChatItem(content: .user("What's the latest iOS version?")), answer,
            ChatItem(content: .user("What's new in it?")), stopped,
        ]
        return ChatView(model: ChatModel(conversationID: UUID(), runner: PreviewTurnRunner(), history: items))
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

#if DEBUG
    import IBuddyDesignSystem

    #Preview("Sources sheet: 20 sources at the medium detent") {
        let sources = (1...20).compactMap { index -> SourceItem? in
            guard let url = URL(string: "https://site\(index % 7).example/article/\(index)") else { return nil }
            return SourceItem(url: url, title: index % 5 == 0 ? "" : "Article number \(index) about iOS 27.3")
        }
        return Color.clear.sheet(isPresented: .constant(true)) { SourcesSheet(sources: sources) {} }
    }
#endif
