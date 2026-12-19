import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyAgent

/// One token per character, so the arithmetic in a test is easy to follow.
private struct CharacterEstimator: TokenEstimator {
    func estimateTokens(in text: String) -> Int { text.count }
}

private func photo(_ name: String) -> InputAttachment {
    InputAttachment(
        filename: name, typeIdentifier: "public.jpeg", kind: .image, storagePath: "c/\(name).jpg", byteCount: 10)
}

private func document(_ name: String, characters: Int) -> InputAttachment {
    InputAttachment(
        filename: name, typeIdentifier: "com.adobe.pdf", kind: .document, storagePath: "c/\(name)", byteCount: 10,
        extractedTextPath: "c/\(name).txt", extraction: ExtractionSummary(characters: characters))
}

@Suite("ContextBudget with attachments")
struct AttachmentBudgetFunctionTests {
    private let budget = ContextBudget(estimator: CharacterEstimator(), tokensPerImage: 1_000, readsImages: true)

    @Test(.spec("context-budget/images-count-toward-the-budget"))
    func imagesCountTowardTheBudget() throws {
        let earlier = ChatMessage.user("look at these", attachments: [photo("a"), photo("b")])
        let messages: [ChatMessage] = [earlier, .assistant("Two cats."), .user("and now?")]
        let textOnly: [ChatMessage] = [.user("look at these"), .assistant("Two cats."), .user("and now?")]

        let with = try budget.fit(system: "sys", messages: messages, tools: [], window: 2_000, margin: 0.1)
        let without = try budget.fit(system: "sys", messages: textOnly, tools: [], window: 2_000, margin: 0.1)

        #expect(without.droppedMessages == 0, "The text alone fits, so the images are what doesn't")
        #expect(with.droppedMessages == 2, "The older message goes, with its images")
        #expect(with.messages.last?.content == "and now?")
        #expect(!with.messages.contains { !$0.attachments.isEmpty })
    }

    @Test(.spec("context-budget/current-message-s-images-are-kept"))
    func currentMessagesImagesAreKept() throws {
        let older = (0..<6).flatMap { index -> [ChatMessage] in
            [.user("question \(index) " + String(repeating: ".", count: 200)), .assistant("answer \(index)")]
        }
        let current = ChatMessage.user("compare", attachments: [photo("a"), photo("b"), photo("c")])

        let fitted = try budget.fit(system: "sys", messages: older + [current], tools: [], window: 4_500, margin: 0.1)

        #expect(fitted.droppedMessages > 0, "History is trimmed")
        #expect(fitted.messages.last?.attachments.count == 3, "All three images of the current message stay")
        #expect(fitted.messages.last?.content == "compare")
    }

    @Test("a model that can't read images only pays for a note")
    func imagesCostANoteWithoutVision() throws {
        let blind = ContextBudget(estimator: CharacterEstimator(), tokensPerImage: 1_000, readsImages: false)
        let message = ChatMessage.user("look", attachments: [photo("a"), photo("b")])
        #expect(blind.tokens(of: [message]) < 300)
        #expect(budget.tokens(of: [message]) > 2_000)
    }

    @Test("when the current message's images don't fit at all, the turn fails as context too long")
    func imagesThatCannotFit() {
        let current = ChatMessage.user("x", attachments: (0..<5).map { photo("p\($0)") })
        #expect(throws: ProviderError.contextTooLong) {
            try budget.fit(system: "sys", messages: [current], tools: [], window: 3_000, margin: 0.1)
        }
    }

    @Test(.spec("context-budget/several-files-share-the-budget"))
    func severalFilesShareTheBudget() throws {
        let first = document("one.txt", characters: 4_000)
        let second = document("two.txt", characters: 4_000)
        let message = ChatMessage.user("summarize both", attachments: [first, second])

        let fitted = try budget.fit(system: "sys", messages: [message], tools: [], window: 3_000, margin: 0.1)

        let one = try #require(fitted.documentAllowances[first.id])
        let two = try #require(fitted.documentAllowances[second.id])
        #expect(one > 0 && two > 0 && abs(one - two) <= 1, "Each gets an even share")
        #expect(one < 4_000 && two < 4_000)
        #expect(budget.tokens(of: fitted.messages, allowances: fitted.documentAllowances) <= 2_700)
    }

    @Test("the shares of several cut files add up to no more than the room left, whatever the window")
    func sharesNeverOverflowTheBudget() throws {
        // Lengths that divide by three leave no slack from rounding a whole file up to tokens.
        let first = document("one.txt", characters: 3_999)
        let second = document("two.txt", characters: 3_999)
        let third = document("three.txt", characters: 3_999)
        let message = ChatMessage.user("summarize all three", attachments: [first, second, third])

        // Each window leaves a different remainder to split, so the rounding of every share is exercised.
        for window in 2_400..<2_430 {
            let fitted = try budget.fit(system: "sys", messages: [message], tools: [], window: window, margin: 0.1)
            let used = budget.tokens(of: [.system("sys")] + [message], allowances: fitted.documentAllowances)
            #expect(used <= Int(Double(window) * 0.9), "window \(window)")
        }
    }

    @Test("a short file keeps all it has and leaves its share to the longer ones")
    func shortFileKeepsItsText() throws {
        let short = document("short.txt", characters: 100)
        let long = document("long.txt", characters: 9_000)
        let message = ChatMessage.user("read", attachments: [short, long])

        let fitted = try budget.fit(system: "sys", messages: [message], tools: [], window: 3_000, margin: 0.1)

        #expect(fitted.documentAllowances[short.id] == nil, "The short file is whole")
        #expect(try #require(fitted.documentAllowances[long.id]) > 1_500, "The long file gets what is left")
    }

    @Test("a document that fits is not cut")
    func fittingDocumentIsWhole() throws {
        let note = document("note.txt", characters: 300)
        let fitted = try budget.fit(
            system: "sys", messages: [.user("read", attachments: [note])], tools: [], window: 3_000, margin: 0.1)
        #expect(fitted.documentAllowances.isEmpty)
    }
}

@Suite("Attached text that doesn't fit")
struct TruncatedAttachmentTests {
    private func onDevice(window: Int = 1_200) -> MockProvider {
        MockProvider(
            id: "local", displayName: "Local", capabilities: .mock(isOnDevice: true, contextWindowTokens: window),
            responses: [.text("Summary.")])
    }

    private func cloud(window: Int = 100_000) -> MockProvider {
        MockProvider(
            id: "cloud", displayName: "Cloud", capabilities: .mock(isOnDevice: false, contextWindowTokens: window),
            responses: [.text("Summary.")])
    }

    private func run(
        _ providers: [MockProvider], store: FakeAttachmentStore, attachments: [InputAttachment],
        configuration: RoutingConfiguration = RoutingConfiguration(defaultProviderID: "local")
    ) async throws -> [TurnEvent] {
        let orchestrator = Orchestrator(
            catalog: makeCatalog([]), providers: providers, confirmations: RecordingConfirmationPresenter(),
            routing: { configuration }, router: OfferEverythingRouter(), attachments: store)
        return try await orchestrator.run(TurnRequest(messages: [.user("summarize this", with: attachments)]))
            .collectAll()
    }

    @Test(.spec("context-budget/long-pdf-with-the-on-device-model"))
    func longPDFWithTheOnDeviceModel() async throws {
        let store = FakeAttachmentStore()
        let text = String(repeating: "Clause one applies. ", count: 1_500)
        let pdf = store.addDocument("lease.pdf", text: text)
        let local = onDevice()

        let events = try await run([local, cloud()], store: store, attachments: [pdf])

        #expect(events.outcome?.isCompleted == true, "The turn is answered, not failed")
        let sent = try #require(local.requests.first?.messages.last { $0.role == .user })
        #expect(sent.partsText.contains("Clause one applies."))
        #expect(
            sent.partsText.contains("[truncated:")
                && sent.partsText.contains("of \(text.count) characters of lease.pdf included]"))
        let notice = try #require(
            events.compactMap { if case .attachmentsTruncated(let truncated) = $0 { truncated } else { nil } }.first)
        #expect(notice.files.map(\.filename) == ["lease.pdf"])
        #expect(notice.files[0].totalCharacters == text.count && notice.files[0].includedCharacters < text.count)
        #expect(notice.largerModelName == "Cloud", "A model with a larger window is named")
    }

    @Test("in a conversation that stays on-device the notice never names a cloud model")
    func noCloudModelInARestrictedConversation() async throws {
        let store = FakeAttachmentStore()
        let pdf = store.addDocument("lease.pdf", text: String(repeating: "Clause. ", count: 1_000))
        let configuration = RoutingConfiguration(defaultProviderID: "local", staysOnDevice: true)

        let events = try await run(
            [onDevice(), cloud()], store: store, attachments: [pdf], configuration: configuration)

        let notice = try #require(
            events.compactMap { if case .attachmentsTruncated(let truncated) = $0 { truncated } else { nil } }.first)
        #expect(notice.largerModelName == nil)
    }

    @Test("nothing is named when no other model has a larger window")
    func noLargerModel() async throws {
        let store = FakeAttachmentStore()
        let pdf = store.addDocument("lease.pdf", text: String(repeating: "Clause. ", count: 1_000))

        let events = try await run([onDevice(), cloud(window: 800)], store: store, attachments: [pdf])

        let notice = try #require(
            events.compactMap { if case .attachmentsTruncated(let truncated) = $0 { truncated } else { nil } }.first)
        #expect(notice.largerModelName == nil)
    }

    @Test("a larger model that can't answer right now is not named")
    func unavailableLargerModelIsNotNamed() async throws {
        let store = FakeAttachmentStore()
        let pdf = store.addDocument("lease.pdf", text: String(repeating: "Clause one applies. ", count: 1_500))
        let signedOut = MockProvider(
            id: "cloud", displayName: "Cloud", capabilities: .mock(isOnDevice: false, contextWindowTokens: 100_000),
            availability: .unavailable(.signedOut))

        let events = try await run([onDevice(), signedOut], store: store, attachments: [pdf])

        let notice = try #require(
            events.compactMap { if case .attachmentsTruncated(let truncated) = $0 { truncated } else { nil } }.first)
        #expect(notice.largerModelName == nil, "Only a model that can answer now is suggested")
    }

    @Test("several long files are each cut, and both are named")
    func severalFilesAreNamed() async throws {
        let store = FakeAttachmentStore()
        let first = store.addDocument("one.txt", text: String(repeating: "alpha ", count: 1_500))
        let second = store.addDocument("two.txt", text: String(repeating: "beta ", count: 1_500))
        let local = onDevice(window: 2_000)

        let events = try await run([local], store: store, attachments: [first, second])

        let notice = try #require(
            events.compactMap { if case .attachmentsTruncated(let truncated) = $0 { truncated } else { nil } }.first)
        #expect(Set(notice.files.map(\.filename)) == ["one.txt", "two.txt"])
        let sent = try #require(local.requests.first?.messages.last { $0.role == .user })
        #expect(sent.partsText.contains("of one.txt included]") && sent.partsText.contains("of two.txt included]"))
    }

    @Test("a document that fits produces no notice")
    func nothingCutNoNotice() async throws {
        let store = FakeAttachmentStore()
        let note = store.addDocument("short.txt", text: "just a line")

        let events = try await run([onDevice()], store: store, attachments: [note])

        #expect(!events.contains { if case .attachmentsTruncated = $0 { true } else { false } })
    }
}
