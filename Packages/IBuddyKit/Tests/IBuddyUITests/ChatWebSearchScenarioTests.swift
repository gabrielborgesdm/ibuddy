import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyDesignSystem
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import SwiftUI
import Testing

@testable import IBuddyUI

/// What a turn that searches the web shows: the status, the answer and its Sources.
@Suite("Chat: web search")
@MainActor
struct ChatWebSearchScenarioTests {  // swiftlint:disable:this type_body_length
    static let searching = ToolStatusText.searchingWeb
    static let untrusted = TurnEvent.policyChanged(EffectivePolicy(trust: .untrusted, cloudAllowed: true))

    static func citation(_ address: String, _ title: String) -> WebCitation {
        guard let url = URL(string: address), let citation = WebCitation(url: url, title: title) else {
            preconditionFailure("A test citation is a valid web address")
        }
        return citation
    }

    static let apple = citation(
        "https://www.apple.com/newsroom/2026/12/ios-27-3/?utm_source=openai", "Apple expands Siri AI - Apple")
    static let support = citation("https://support.apple.com/en-us/122868?utm_source=openai", "About iOS 27 Updates")
    static let verge = citation("https://www.theverge.com/apple/ios-27-3#siri", "iOS 27.3 is out - The Verge")

    struct Rig {
        let runner: PreviewTurnRunner
        let model: ChatModel
        let heard: ChatTurnScenarioTests.Heard
    }

    private func rig(history: [ChatItem] = []) -> Rig {
        let runner = PreviewTurnRunner()
        let heard = ChatTurnScenarioTests.Heard()
        let model = ChatModel(
            conversationID: UUID(), runner: runner, history: history, clipboard: RecordingClipboard(),
            announce: { heard.all.append($0) })
        return Rig(runner: runner, model: model, heard: heard)
    }

    private func send(_ text: String, in rig: Rig) {
        rig.model.draft = text
        rig.model.send()
    }

    private func searchStarts(in rig: Rig) async {
        rig.runner.emit(Self.untrusted)
        rig.runner.emit(.toolStatus(Self.searching))
        _ = await eventually { rig.model.toolActivity == .running(Self.searching) }
    }

    private func lastAnswer(_ model: ChatModel) -> (item: ChatItem, context: AnswerContext)? {
        model.items.last { $0.assistantText != nil }.flatMap { item in model.answers[item.id].map { (item, $0) } }
    }

    private func finishedAnswer(citing citations: [WebCitation], in rig: Rig) async -> AnswerContext? {
        send("What's the latest iOS version?", in: rig)
        await searchStarts(in: rig)
        rig.runner.emit(.text("It's **iOS 27.3**."))
        for citation in citations { rig.runner.emit(.citation(citation)) }
        rig.runner.emit(.finished(.completed))
        rig.runner.finish()
        _ = await eventually { !rig.model.isStreaming }
        return lastAnswer(rig.model)?.context
    }

    // MARK: The status

    @Test(.spec("chat/status-while-searching"))
    func statusWhileSearching() async throws {
        let rig = rig()
        send("What's the latest iOS version?", in: rig)
        await searchStarts(in: rig)

        #expect(rig.model.toolActivity == .running("Searching the web…"))
        #expect(!rig.model.isThinking, "The status takes the thinking indicator's place")

        rig.runner.emit(.text("It's iOS 27.3."))
        #expect(await eventually { rig.model.items.last?.assistantText == "It's iOS 27.3." })
        #expect(rig.model.toolActivity == nil, "The first words replace the status")
    }

    @Test(.spec("chat/several-searches-in-a-row"))
    func severalSearchesInARow() async throws {
        let rig = rig()
        send("What's new in iOS 27.3?", in: rig)
        await searchStarts(in: rig)
        // The agent shows one status for searches in a row, so the events after the first are only citations
        // and repeats of the same status.
        rig.runner.emit(.toolStatus(Self.searching))
        rig.runner.emit(.citation(Self.apple))
        rig.runner.emit(.toolStatus(Self.searching))
        #expect(rig.model.toolActivity == .running(Self.searching), "The status stays")
        #expect(!rig.model.isThinking, "…with no thinking indicator in between")
        // The answer's first words come after every repeat, so once they carry the citation, all were handled.
        rig.runner.emit(.text("Here's what's new."))
        #expect(await eventually { rig.model.items.last?.sources.count == 1 })

        #expect(rig.heard.all.filter { $0 == Self.searching }.count == 1, "VoiceOver hears it once")
    }

    @Test(.spec("chat/search-after-the-first-words"))
    func searchAfterTheFirstWords() async throws {
        let rig = rig()
        send("Is my iPhone up to date?", in: rig)
        rig.runner.emit(.text("Let me check. "))
        #expect(await eventually { rig.model.items.last?.assistantText == "Let me check. " })
        let answer = try #require(rig.model.items.last)

        await searchStarts(in: rig)

        #expect(rig.model.toolActivity == .running(Self.searching), "The status replaces the streaming marker")
        #expect(rig.model.items.last?.state == .streaming, "The sentence stays an answer still arriving")

        rig.runner.emit(.text("It's iOS 27.3."))
        #expect(await eventually { rig.model.items.last?.assistantText == "Let me check. It's iOS 27.3." })
        #expect(rig.model.items.last?.id == answer.id, "The rest continues in the same answer")
        #expect(rig.model.toolActivity == nil)
    }

    @Test(.spec("chat/voiceover-announces-the-search-once"))
    func voiceOverAnnouncesTheSearchOnce() async throws {
        let rig = rig()
        _ = await finishedAnswer(citing: [Self.apple], in: rig)

        #expect(rig.heard.all == ["IBuddy is thinking", "Searching the web…", "IBuddy answered, with 1 source"])
    }

    @Test(.spec("chat/search-status-goes-away-when-the-turn-is-stopped"))
    func searchStatusGoesAwayWhenStopped() async throws {
        let rig = rig()
        send("What's the latest iOS version?", in: rig)
        await searchStarts(in: rig)

        rig.model.stop()

        #expect(rig.model.toolActivity == nil, "The search status disappears")
        #expect(!rig.model.isThinking)
        #expect(rig.model.items.map(\.isUser) == [true], "No answer, so no Sources, as for any turn stopped early")
        #expect(rig.model.answers.isEmpty)
    }

    // MARK: Sources

    @Test(.spec("chat/sources-after-a-search"))
    func sourcesAfterASearch() async throws {
        let rig = rig()
        let context = try #require(await finishedAnswer(citing: [Self.support, Self.apple, Self.verge], in: rig))

        #expect(context.sources.count == 3, "The action row offers Sources")
        let answer = try #require(lastAnswer(rig.model))
        rig.model.showSources(for: answer.item.id)

        let shown = try #require(rig.model.shownSources)
        #expect(shown.map(\.url) == [Self.support.url, Self.apple.url, Self.verge.url], "In the order first cited")
        #expect(
            shown.map(\.title) == [
                "About iOS 27 Updates", "Apple expands Siri AI - Apple", "iOS 27.3 is out - The Verge",
            ])
        #expect(shown.map(\.detail) == ["support.apple.com", "apple.com", "theverge.com"])

        rig.model.dismissSources()
        #expect(rig.model.shownSources == nil)
    }

    @Test(.spec("chat/opening-a-source"))
    func openingASource() async throws {
        let rig = rig()
        _ = await finishedAnswer(citing: [Self.verge], in: rig)
        let id = try #require(lastAnswer(rig.model)?.item.id)

        rig.model.showSources(for: id)
        let row = try #require(rig.model.shownSources?.first)
        var opened: [URL] = []
        let openURL = OpenURLAction { url in
            opened.append(url)
            return .handled
        }

        SourcesSheet.open(row, with: openURL)

        #expect(
            opened.map(\.absoluteString) == ["https://www.theverge.com/apple/ios-27-3#siri"],
            "The exact cited address is handed to the system, fragment included")
        #expect(
            ChatModel.sources(of: [Self.apple]).first?.url == Self.apple.url, "Tracking parameters are kept as cited")
    }

    @Test(.spec("chat/site-comes-from-the-address"))
    func siteComesFromTheAddress() throws {
        let posing = Self.citation("https://evil.example/apple-newsroom", "apple.com")

        let item = try #require(ChatModel.sources(of: [posing]).first)

        #expect(item.title == "apple.com", "The title is shown as written")
        #expect(item.detail == "evil.example", "…but the site comes from the address")
    }

    @Test(.spec("chat/source-without-a-title"))
    func sourceWithoutATitle() throws {
        let untitled = Self.citation("https://www.apple.com/ios/ios-27/", "")

        let item = try #require(ChatModel.sources(of: [untitled]).first)

        #expect(item.title == "apple.com", "The site is the title")
        #expect(item.detail == "/ios/ios-27/", "…and the path goes below it")
    }

    @Test(.spec("chat/answer-without-citations-has-no-sources"))
    func answerWithoutCitationsHasNoSources() async throws {
        let rig = rig()
        // A search that cited nothing, like the weather.
        let context = try #require(await finishedAnswer(citing: [], in: rig))

        #expect(context.sources.isEmpty, "No Sources in the action row or the long-press menu")
        let answer = try #require(lastAnswer(rig.model))
        rig.model.showSources(for: answer.item.id)
        #expect(rig.model.shownSources == nil)
    }

    @Test(.spec("chat/search-a-tool-then-the-rest-of-the-answer"))
    func searchAToolThenTheRest() async throws {
        let rig = rig()
        send("When is the next eclipse? Remind me.", in: rig)
        await searchStarts(in: rig)
        rig.runner.emit(.text("It's on 2 August 2027."))
        rig.runner.emit(.citation(Self.apple))
        rig.runner.emit(.toolStarted(ChatTurnScenarioTests.call, nil))
        rig.runner.emit(.toolFinished(ChatTurnScenarioTests.run))
        rig.runner.emit(.text("I added a reminder."))
        rig.runner.emit(.citation(Self.support))
        rig.runner.emit(.finished(.completed))
        rig.runner.finish()
        #expect(await eventually { !rig.model.isStreaming })

        let rows = rig.model.items.compactMap { item in rig.model.answers[item.id] }.filter(\.isLastOfTurn)
        #expect(rows.count == 1, "One action row, under the end of the answer")
        #expect(rows.first?.sources.map(\.url) == [Self.apple.url, Self.support.url], "It lists both pages")
    }

    @Test(.spec("chat/stopped-answer-keeps-the-sources-it-cited"))
    func stoppedAnswerKeepsItsSources() async throws {
        let rig = rig()
        send("What's new?", in: rig)
        await searchStarts(in: rig)
        rig.runner.emit(.text("Siri got smarter."))
        rig.runner.emit(.citation(Self.apple))
        #expect(await eventually { lastAnswer(rig.model)?.context.sources.count == 1 })

        rig.model.stop()

        let answer = try #require(lastAnswer(rig.model))
        #expect(answer.item.state == .stopped)
        #expect(answer.context.turnEnded && answer.context.isLastOfTurn, "The stopped answer has its action row")
        #expect(answer.context.sources.map(\.url) == [Self.apple.url], "…with Sources listing that page")
    }

    @Test(.spec("chat/answer-cut-off-by-a-provider-stop-keeps-its-sources"))
    func providerStopKeepsSources() async throws {
        let rig = rig()
        send("What's new?", in: rig)
        await searchStarts(in: rig)
        rig.runner.emit(.text("Siri got smarter"))
        rig.runner.emit(.citation(Self.apple))
        let stop = ProviderStop(providerID: .chatGPT, providerName: "ChatGPT", reason: .unavailable(.usageLimitReached))
        rig.runner.emit(.finished(.providerStopped(stop, TurnCheckpoint(messages: []))))
        rig.runner.finish()
        #expect(await eventually { !rig.model.isStreaming })

        let answer = try #require(lastAnswer(rig.model))
        #expect(answer.context.sources.map(\.url) == [Self.apple.url], "The partial answer shows Sources")
        let answerIndex = try #require(rig.model.items.firstIndex { $0.id == answer.item.id })
        let cardIndex = try #require(
            rig.model.items.firstIndex { if case .stop = $0.content { true } else { false } })
        #expect(answerIndex < cardIndex, "…above the stop card")
    }

    @Test(.spec("chat/sources-survive-relaunch"))
    func sourcesSurviveRelaunch() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "relaunch-\(UUID().uuidString)/IBuddy.store")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var stack: PersistenceStack? = try PersistenceStack(storeURL: url)
        let store = try #require(stack?.conversations)
        let conversation = try await store.createConversation()
        _ = try await store.append(NewMessage(role: .user, content: "What's new?"), to: conversation.id)
        let answer = try await store.append(
            NewMessage(role: .assistant, content: "Siri got smarter.", containsUntrusted: true), to: conversation.id)
        try await store.update(answer.id, with: MessageUpdate(sources: [Self.support, Self.apple]))
        stack = nil

        // The app is relaunched: a new store and a new screen over the same file.
        let relaunched = try PersistenceStack(storeURL: url)
        let items = ChatItem.items(from: try await relaunched.conversations.messages(in: conversation.id))
        let model = ChatModel(conversationID: conversation.id, runner: PreviewTurnRunner(), history: items)

        let shown = try #require(lastAnswer(model))
        #expect(shown.context.sources.map(\.url) == [Self.support.url, Self.apple.url], "The same pages, in order")
        model.showSources(for: shown.item.id)
        #expect(model.shownSources?.map(\.title) == ["About iOS 27 Updates", "Apple expands Siri AI - Apple"])
    }

    // MARK: Notes cited by path

    private func note(_ id: String, _ path: String, title: String) -> NoteCitation {
        NoteCitation(
            id: id, kind: .note, title: title, pluginID: "ibuddy.obsidian", sourceID: "vault", documentID: path)
    }

    /// Regression for Try it round 2: an answer that found nothing showed every note its searches returned.
    @Test("once a turn ends, its Sources hold only the notes the answer links to")
    func sourcesAreOnlyTheLinkedNotes() async throws {
        let rig = rig()
        send("Where is my plan?", in: rig)
        rig.runner.emit(.noteCitation(note("n1", "Notes/Plan.md", title: "Plan")))
        rig.runner.emit(.noteCitation(note("n2", "Notes/Ideas.md", title: "Ideas")))
        rig.runner.emit(.noteCitation(note("n3", "Notes/Budget.md", title: "Budget")))
        rig.runner.emit(.text("It is in [Plan](ibuddy-source://n1), next to [Budget](Notes/Budget.md)."))
        rig.runner.emit(.finished(.completed))
        rig.runner.finish()
        _ = await eventually { !rig.model.isStreaming }

        let shown = try #require(lastAnswer(rig.model))
        #expect(shown.context.sources.map(\.title) == ["Plan", "Budget"])

        send("And my recipes?", in: rig)
        rig.runner.emit(.noteCitation(note("n4", "Notes/Soup.md", title: "Soup")))
        rig.runner.emit(.text("I couldn't find any recipes."))
        rig.runner.emit(.finished(.completed))
        rig.runner.finish()
        _ = await eventually { !rig.model.isStreaming }
        #expect(try #require(lastAnswer(rig.model)).context.sources.isEmpty)
    }

    @Test("NoteCitation.linked keeps the cited ones, by link or by path, in order")
    func linkedFilter() {
        let all = [
            note("a1", "A/One.md", title: "One"), note("b2", "B/Two Words.md", title: "Two"),
            note("c3", "C.md", title: "C"),
        ]
        #expect(
            NoteCitation.linked(all, in: "See [Two](B/Two%20Words.md) and [One](ibuddy-source://A1).").map(\.id) == [
                "a1", "b2",
            ])
        #expect(NoteCitation.linked(all, in: "Nothing matched.").isEmpty)
    }

    @Test("a note a turn cites is found by its path, whatever the case, and an earlier turn's is not")
    func ledgerHoldsOnlyThisTurnsPaths() async throws {
        let rig = rig()
        send("What is in my plan?", in: rig)
        rig.runner.emit(.noteCitation(note("n1", "Notes/Plan.md", title: "Plan")))
        rig.runner.emit(.text("See [the plan](Notes/Plan.md)."))
        rig.runner.emit(.finished(.completed))
        rig.runner.finish()
        _ = await eventually { !rig.model.isStreaming }
        let first = try #require(lastAnswer(rig.model)?.item.id)

        let ledger = rig.model.sourceLedger(for: first)
        #expect(ledger.id(forPath: "Notes/Plan.md") == "n1")
        #expect(ledger.id(forPath: "notes/PLAN.md") == "n1", "Case-insensitively, when only one path matches")
        #expect(ledger.id(forPath: "./Notes/Plan%2Emd") == "n1")

        // A second turn cites another note. The first turn's note is not in this turn's ledger.
        rig.model.draft = "And the budget?"
        rig.model.send()
        rig.runner.emit(.noteCitation(note("n2", "Notes/Budget.md", title: "Budget")))
        rig.runner.emit(.text("See [the budget](Notes/Budget.md)."))
        rig.runner.emit(.finished(.completed))
        rig.runner.finish()
        _ = await eventually { !rig.model.isStreaming }
        let later = try #require(lastAnswer(rig.model)?.item.id)
        #expect(later != first)
        let latest = rig.model.sourceLedger(for: later)
        #expect(latest.id(forPath: "Notes/Budget.md") == "n2")
        #expect(latest.id(forPath: "Notes/Plan.md") == nil, "The previous turn's citation is absent")
        #expect(rig.model.sourceLedger(for: first).id(forPath: "Notes/Budget.md") == nil)
    }
}
