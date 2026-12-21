import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyUI

@Suite("ChatModel stops")
@MainActor
struct ProviderStopModelTests {
    private let conversationID = UUID()
    private let local = ProviderOffer(id: "apple", displayName: "Apple Intelligence", isOnDevice: true)

    private func stop(
        _ reason: StopReason = .unavailable(.usageLimitReached), offer: ProviderOffer? = nil
    ) -> ProviderStop {
        ProviderStop(
            providerID: .chatGPT, providerName: "ChatGPT", reason: reason, offer: offer ?? local)
    }

    private func stopped(_ stop: ProviderStop, text: String? = nil) -> [PreviewTurnRunner.Step] {
        var steps: [PreviewTurnRunner.Step] = []
        if let text { steps.append(.event(.text(text))) }
        steps.append(.event(.finished(.providerStopped(stop, TurnCheckpoint(messages: [])))))
        return steps
    }

    private func answered(_ text: String) -> [PreviewTurnRunner.Step] {
        [.event(.text(text)), .event(.finished(.completed))]
    }

    private func cards(_ model: ChatModel) -> [ChatItem.StopCard] {
        model.items.compactMap { if case .stop(let card) = $0.content { card } else { nil } }
    }

    private func settled(_ model: ChatModel) async -> Bool { await eventually { !model.isStreaming } }

    private func send(_ model: ChatModel, _ text: String = "hello") async {
        model.draft = text
        model.send()
        _ = await settled(model)
    }

    @Test("a stopped turn shows its card after the streamed text, and ends the turn")
    func stopShowsACard() async {
        let runner = PreviewTurnRunner(scripts: [stopped(stop(), text: "Half an ans")])
        let model = ChatModel(conversationID: conversationID, runner: runner)

        await send(model)

        #expect(model.items.map(\.isStop) == [false, false, true], "The message, the streamed text, then the card")
        #expect(model.items[1].assistantText == "Half an ans", "The text stays")
        #expect(cards(model).first?.isLive == true)
        #expect(!model.isStreaming)
        #expect(!model.canRetry, "The card has its own Retry")
    }

    @Test(.spec("model-routing/answer-on-device-after-a-stop"))
    func answerWithTheOffer() async throws {
        let runner = PreviewTurnRunner(scripts: [stopped(stop()), answered("From the device.")])
        let model = ChatModel(conversationID: conversationID, runner: runner)
        await send(model)
        let id = try #require(model.items.last { $0.isStop }?.id)

        model.answerWithOffer(id)
        #expect(await settled(model))
        #expect(await eventually { model.items.last?.assistantText == "From the device." })

        #expect(runner.resumedProviders == ["apple"])
        #expect(runner.inputs.count == 1, "The message is not sent again")
        #expect(cards(model).map(\.isLive) == [false], "The warning stays as a note above the answer")
    }

    @Test(.spec("model-routing/retry-uses-the-same-provider"))
    func retryUsesTheSameProvider() async throws {
        let runner = PreviewTurnRunner(scripts: [stopped(stop(.network)), answered("Back.")])
        let model = ChatModel(conversationID: conversationID, runner: runner)
        await send(model)

        model.retryStop(try #require(model.items.last { $0.isStop }?.id))
        #expect(await eventually { model.items.last?.assistantText == "Back." })

        #expect(runner.resumedProviders == [.chatGPT])
    }

    @Test(.spec("model-routing/no-provider-can-serve"))
    func retryRoutesAgainWhenNoProviderCanServe() async throws {
        let nothing = ProviderStop(
            providerID: "apple", providerName: "Apple Intelligence", reason: .unavailable(.turnedOffByUser),
            issues: [.init(providerName: "ChatGPT", reason: .signedOut)])
        let runner = PreviewTurnRunner(scripts: [stopped(nothing), answered("Now it works.")])
        let model = ChatModel(conversationID: conversationID, runner: runner)
        await send(model)
        #expect(cards(model).first?.stop.noProviderCanServe == true)

        model.retryStop(try #require(model.items.last { $0.isStop }?.id))
        #expect(await eventually { model.items.last?.assistantText == "Now it works." })

        #expect(runner.resumedProviders == [nil], "Retry routes the message again, so the fixed provider answers")
        #expect(runner.inputs.count == 1, "The message is not sent again")
    }

    @Test("a turn that stops again replaces its card")
    func stopsAgain() async throws {
        let runner = PreviewTurnRunner(scripts: [stopped(stop(.network)), stopped(stop(.rateLimited))])
        let model = ChatModel(conversationID: conversationID, runner: runner)
        await send(model)

        model.retryStop(try #require(model.items.last { $0.isStop }?.id))
        #expect(await eventually { cards(model).first?.stop.reason == .rateLimited })

        #expect(cards(model).count == 1, "One card for the turn")
        #expect(cards(model).first?.isLive == true)
    }

    @Test(.spec("model-routing/a-new-message-retires-the-warning-s-actions"))
    func newMessageRetires() async throws {
        let runner = PreviewTurnRunner(scripts: [stopped(stop()), answered("Next.")])
        let model = ChatModel(conversationID: conversationID, runner: runner)
        await send(model)

        await send(model, "something else")
        let id = try #require(model.items.first { $0.isStop }?.id)
        model.answerWithOffer(id)

        #expect(cards(model).map(\.isLive) == [false])
        #expect(runner.resumedProviders.isEmpty, "A retired card can't be used")
    }

    @Test(.spec("model-routing/retry-after-managing-usage"))
    func manageUsageAddsRetry() async throws {
        let opened = URLLog()
        let account = PreviewChatGPTAccount(state: .signedIn(email: "a@b.c"), welcome: true)
        let chatGPT = ChatGPTSettingsModel(account: account, openURL: { opened.urls.append($0) })
        let runner = PreviewTurnRunner(scripts: [stopped(stop()), answered("Back.")])
        let model = ChatModel(conversationID: conversationID, runner: runner, chatGPT: chatGPT)
        await send(model)
        let id = try #require(model.items.last { $0.isStop }?.id)

        model.manageUsage(id)

        #expect(await eventually { !opened.urls.isEmpty })
        #expect(cards(model).first?.openedManageUsage == true, "The warning now offers Retry")

        model.retryStop(id)
        #expect(await eventually { model.items.last?.assistantText == "Back." })
        #expect(runner.resumedProviders == [.chatGPT], "ChatGPT is asked to answer the same message")
    }

    // MARK: Signing in from the card

    private func signedOutStop() -> ProviderStop { stop(.unavailable(.signedOut)) }

    @Test(.spec("model-routing/signing-in-from-the-warning-answers-with-chatgpt"))
    func signInFromTheCard() async throws {
        let account = PreviewChatGPTAccount()
        let chatGPT = ChatGPTSettingsModel(account: account, openURL: { _ in })
        let runner = PreviewTurnRunner(scripts: [stopped(signedOutStop()), answered("Hi from ChatGPT.")])
        let model = ChatModel(conversationID: conversationID, runner: runner, chatGPT: chatGPT)
        await send(model)
        let id = try #require(model.items.last { $0.isStop }?.id)

        await model.signIn(id) { _ in try? await Task.sleep(for: .seconds(60)) }

        #expect(model.showsWelcome, "A first sign-in shows the disclosure first")
        #expect(runner.resumedProviders.isEmpty, "Nothing is sent before Continue")

        await model.continueFromWelcome()
        #expect(await eventually { model.items.last?.assistantText == "Hi from ChatGPT." })
        #expect(runner.resumedProviders == [.chatGPT])
    }

    @Test(.spec("chatgpt-sign-in/welcome-sheet-after-the-first-sign-in"))
    func welcomeLinksToManageUsage() async {
        let opened = URLLog()
        let chatGPT = ChatGPTSettingsModel(
            account: PreviewChatGPTAccount(state: .signedIn(email: "a@b.c")), openURL: { opened.urls.append($0) })
        let model = ChatModel(conversationID: conversationID, runner: PreviewTurnRunner(scripts: []), chatGPT: chatGPT)

        model.manageUsageFromWelcome()

        #expect(
            await eventually { opened.urls.map(\.absoluteString) == ["https://chatgpt.com/settings/usage"] },
            "The welcome sheet's link opens ChatGPT's usage settings")
    }

    @Test("a sign-in from the card with the welcome already accepted answers at once")
    func signInWithTheWelcomeAccepted() async throws {
        let account = PreviewChatGPTAccount(welcome: true)
        let chatGPT = ChatGPTSettingsModel(account: account, openURL: { _ in })
        let runner = PreviewTurnRunner(scripts: [stopped(signedOutStop()), answered("Hi.")])
        let model = ChatModel(conversationID: conversationID, runner: runner, chatGPT: chatGPT)
        await send(model)

        await model.signIn(try #require(model.items.last { $0.isStop }?.id)) { _ in
            try? await Task.sleep(for: .seconds(60))
        }

        #expect(await eventually { runner.resumedProviders == [.chatGPT] })
    }

    @Test("a cancelled sign-in or a welcome sheet closed without Continue leaves the card as it was")
    func signInThatDoesNotFinish() async throws {
        let account = PreviewChatGPTAccount(callback: nil)
        let chatGPT = ChatGPTSettingsModel(account: account, openURL: { _ in })
        let runner = PreviewTurnRunner(scripts: [stopped(signedOutStop())])
        let model = ChatModel(conversationID: conversationID, runner: runner, chatGPT: chatGPT)
        await send(model)
        let id = try #require(model.items.last { $0.isStop }?.id)

        await model.signIn(id) { _ in }  // the user closes the sheet
        #expect(runner.resumedProviders.isEmpty)
        #expect(cards(model).first?.isLive == true)

        let signingIn = PreviewChatGPTAccount()
        let second = ChatModel(
            conversationID: conversationID, runner: PreviewTurnRunner(scripts: [stopped(signedOutStop())]),
            chatGPT: ChatGPTSettingsModel(account: signingIn, openURL: { _ in }))
        await send(second)
        await second.signIn(try #require(second.items.last { $0.isStop }?.id)) { _ in
            try? await Task.sleep(for: .seconds(60))
        }
        #expect(second.showsWelcome)
        second.dismissWelcome()
        #expect(!second.showsWelcome)
        #expect(cards(second).first?.isLive == true, "The card is unchanged")
    }

    // MARK: Staying on-device

    @Test(.spec("model-routing/later-turns-stay-on-device-after-the-user-chooses-it"))
    func staysOnDevice() async throws {
        let restricted = stop(.dataMustStayOnDevice)
        let runner = PreviewTurnRunner(scripts: [stopped(restricted), answered("Here.")])
        let model = ChatModel(conversationID: conversationID, runner: runner)
        await send(model)
        #expect(!model.staysOnDevice, "Not before the user chooses")

        model.answerWithOffer(try #require(model.items.last { $0.isStop }?.id))
        #expect(await settled(model))
        #expect(model.staysOnDevice)

        let switching = PreviewTurnRunner(scripts: [
            [.event(.conversationStaysOnDevice), .event(.finished(.completed))]
        ])
        let other = ChatModel(conversationID: UUID(), runner: switching)
        await send(other)
        #expect(other.staysOnDevice)
    }

    // MARK: The saved conversation

    @Test("a saved stop comes back as a card, live or retired, after its text")
    func savedStopsComeBack() {
        let saved = stop().stored()
        func message(_ role: ChatRole, _ content: String, stop: StoredStop? = nil) -> StoredMessage {
            StoredMessage(
                id: UUID(), conversationID: conversationID, sequence: 0, role: role, content: content, status: .stopped,
                providerID: nil, createdAt: Date(), toolCallID: nil, toolID: nil, toolName: nil, toolArguments: nil,
                toolIsError: false, cloudAllowed: true, restrictedBy: nil, containsUntrusted: false, attachments: [],
                stop: stop)
        }
        let items = ChatItem.items(from: [
            message(.user, "hi"), message(.assistant, "", stop: saved),
            message(.assistant, "Some text", stop: stop(.network).stored(retired: true)),
            message(.assistant, ""),
        ])

        #expect(items.map(\.isStop) == [false, true, false, true], "A stop on an empty message is only the card")
        #expect(
            cards(ChatModel(conversationID: conversationID, runner: PreviewTurnRunner(), history: items)).map(\.isLive)
                == [true, false])
    }

    @Test(
        .spec("chatgpt-sign-in/nothing-is-sent-before-the-welcome-is-accepted"),
        .spec("chatgpt-sign-in/plan-ends-after-sign-in"))
    func missingConfigurationAndPlanEndFixes() {
        #expect(StopFix.of(.unavailable(.missingConfiguration)) == .openSettings, "Open Settings")
        #expect(StopFix.of(.unavailable(.planNotEligible)) == nil, "No Sign in when the plan doesn't include IBuddy")
    }

    @Test("each reason has the fix the design names")
    func fixes() {
        #expect(StopFix.of(.unavailable(.usageLimitReached)) == .manageUsage)
        #expect(StopFix.of(.unavailable(.signedOut)) == .signIn)
        #expect(StopFix.of(.network) == .retry)
        #expect(StopFix.of(.unavailable(.serviceUnavailable)) == .retry)
        #expect(StopFix.of(.rateLimited) == .retry)
        #expect(StopFix.of(.declined) == .newChat, "Retry would be declined again; a new chat starts without the photo")
        #expect(StopFix.of(.modelNotOffered) == .retry)
        #expect(StopFix.of(.unavailable(.modelNotReady)) == .retry)
        #expect(StopFix.of(.unavailable(.missingConfiguration)) == .openSettings)
        #expect(StopFix.of(.unavailable(.planNotEligible)) == nil)
        #expect(StopFix.of(.dataMustStayOnDevice) == nil)
        #expect(StopFix.of(.unavailable(.turnedOffByUser)) == nil)
        #expect(StopFix.of(.unavailable(.deviceNotEligible)) == nil)
    }
}

// MARK: Image stops

extension ProviderStopModelTests {
    @Test(
        .spec("chat-attachments/images-sent-when-no-model-can-read-them"),
        .spec("chat-attachments/a-stopped-image-turn-is-answered-by-a-new-message"))
    func imageStopOffersNothingAndANewMessageRetiresIt() async throws {
        for reason: StopReason in [.noModelCanReadImages, .cannotReadImages, .tooManyImages(limit: 2)] {
            #expect(StopFix.of(reason) == nil, "An image stop has no fix: Retry would stop again")
        }
        let noModel = ProviderStop(
            providerID: .appleOnDevice, providerName: "Apple Intelligence", reason: .noModelCanReadImages)
        let runner = PreviewTurnRunner(scripts: [stopped(noModel), answered("Hi there.")])
        let model = ChatModel(conversationID: conversationID, runner: runner)
        await send(model, "what's in this photo?")

        let card = try #require(cards(model).first)
        #expect(card.isLive)
        let shown = ProviderStopCard(
            card: card,
            actions: ProviderStopActions(
                answerWithOffer: {}, retry: {}, manageUsage: {}, signIn: {}, openSettings: {}))
        #expect(shown.buttons.isEmpty, "No offer and no Retry")

        await send(model, "never mind, just say hi")

        #expect(model.items.last?.assistantText == "Hi there.", "The new message is answered")
        #expect(cards(model).map(\.isLive) == [false], "The earlier warning stays only as a note")
    }
}

// MARK: A declined turn

extension ProviderStopModelTests {
    private func declinedCard(
        offer: ProviderOffer?, images: Bool, newChat: @escaping () -> Void = {}
    ) -> ProviderStopCard {
        let stop = ProviderStop(
            providerID: "apple", providerName: "Apple Intelligence", reason: .declined, offer: offer,
            involvesImages: images)
        return ProviderStopCard(
            card: ChatItem.StopCard(stop: stop),
            actions: ProviderStopActions(
                answerWithOffer: {}, retry: {}, manageUsage: {}, signIn: {}, openSettings: {}, newChat: newChat))
    }

    @Test(
        "a declined card is never a dead end: it offers New Chat, and a cloud model says what it would send",
        .spec("providers/a-declined-turn-offers-another-model"),
        .spec("providers/a-cloud-offer-says-what-it-sends"),
        .spec("providers/a-declined-warning-with-nothing-to-offer-starts-a-new-chat"))
    func declinedCardOffers() {
        let chatGPT = ProviderOffer(id: .chatGPT, displayName: "ChatGPT", isOnDevice: false)

        let withOffer = declinedCard(offer: chatGPT, images: true)
        #expect(withOffer.buttons == [.offer, .fix(.newChat)])
        #expect(
            withOffer.offerDisclosure == "Sends this conversation, including photos and notes, to ChatGPT (OpenAI).")

        let alone = declinedCard(offer: nil, images: false)
        #expect(alone.buttons == [.fix(.newChat)], "Nothing else to do, so New Chat leads")
        #expect(alone.offerDisclosure == nil)

        let other = ProviderOffer(id: "other", displayName: "Other Model", isOnDevice: false)
        #expect(
            declinedCard(offer: other, images: false).offerDisclosure
                == "Sends this conversation, including photos and notes, to Other Model.")
        let local = ProviderOffer(id: "mine", displayName: "On-device", isOnDevice: true)
        #expect(declinedCard(offer: local, images: false).offerDisclosure == nil, "Nothing leaves the device")
    }

    @Test(
        "New Chat starts a new conversation",
        .spec("providers/a-declined-warning-with-nothing-to-offer-starts-a-new-chat"))
    func newChatAction() {
        var started = 0
        let card = declinedCard(offer: nil, images: false) { started += 1 }

        card.actions.newChat()

        #expect(started == 1)
    }

    @Test(
        "the declined text says the photo is left behind only when the turn had images",
        .spec("providers/the-declined-warning-says-what-happened"))
    func declinedTextVariants() {
        let plain = ProviderStop(providerID: "apple", providerName: "Apple Intelligence", reason: .declined)
        let photo = ProviderStop(
            providerID: "apple", providerName: "Apple Intelligence", reason: .declined, involvesImages: true)

        #expect(plain.message == "The on-device model declined this. Apple's safety filter blocks some requests.")
        #expect(photo.message.hasSuffix("A new chat starts without the photo."))
        // The flag survives being saved with the conversation.
        #expect(ProviderStop(stored: photo.stored())?.involvesImages == true)
        #expect(ProviderStop(stored: plain.stored())?.involvesImages == false)
    }
}
