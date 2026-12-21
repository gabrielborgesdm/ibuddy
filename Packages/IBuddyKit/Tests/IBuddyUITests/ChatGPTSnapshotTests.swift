#if os(iOS)
    import IBuddyAgent
    import IBuddyCore
    import IBuddyServices
    import IBuddyTestSupport
    import SnapshotTesting
    import SwiftUI
    import Testing
    import UIKit

    @testable import IBuddyDesignSystem
    @testable import IBuddyUI

    // Settings and the chat only lay out inside a real iOS scene, so these snapshots are iOS-only.
    // Record them on the pinned simulator: run the tests once, review the images, then run them again.

    /// The ChatGPT section, the welcome sheet and the stop cards, in light and dark at the default and the largest
    /// accessibility text size.
    @Suite("ChatGPT snapshots")
    @MainActor
    struct ChatGPTSnapshotTests {
        /// One way to snapshot: the name it adds to the file, the appearance and the text size.
        struct Variant {
            let name: String
            let scheme: ColorScheme
            let size: DynamicTypeSize
        }

        private static let upToAX3 = [
            Variant(name: "light", scheme: .light, size: .large), Variant(name: "dark", scheme: .dark, size: .large),
            Variant(name: "light-ax3", scheme: .light, size: .accessibility3),
            Variant(name: "dark-ax3", scheme: .dark, size: .accessibility3),
        ]
        private static let upToAX5 = [
            Variant(name: "light", scheme: .light, size: .large), Variant(name: "dark", scheme: .dark, size: .large),
            Variant(name: "light-ax5", scheme: .light, size: .accessibility5),
            Variant(name: "dark-ax5", scheme: .dark, size: .accessibility5),
        ]

        private func snapshot(
            _ screen: some View, named name: String, height: CGFloat = 640, variants: [Variant]? = nil
        ) {
            for variant in variants ?? Self.upToAX3 {
                let (scheme, size) = (variant.scheme, variant.size)
                // Text this large needs more room, and a clipped snapshot would hide what it is there to check.
                let height =
                    size == .accessibility5 ? height * 3.4 : size == .accessibility3 ? height * 2.2 : height
                let controller = UIHostingController(
                    rootView: NavigationStack { screen }.frame(width: 390, height: height)
                        .environment(\.colorScheme, scheme).environment(\.ibForceOpaqueSurfaces, true)
                        .environment(\._accessibilityReduceMotion, true).dynamicTypeSize(size))
                controller.view.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
                controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: height)
                controller.view.layoutIfNeeded()
                assertSnapshot(
                    of: controller.view, as: .image(precision: 0.98, perceptualPrecision: 0.95),
                    named: "\(name)-\(variant.name)-ios", testName: "screen")
            }
        }

        // MARK: The section

        private func section(
            _ account: PreviewChatGPTAccount, then action: (@MainActor (ChatGPTSettingsModel) async -> Void)? = nil
        ) async -> some View {
            let model = ChatGPTSettingsModel(account: account, openURL: { _ in })
            await model.load()
            await action?(model)
            return Form { ChatGPTSettingsSection(model: model) }
        }

        private func signedIn(chosen: String? = "gpt-6-luna", models: Bool = true) -> PreviewChatGPTAccount {
            PreviewChatGPTAccount(
                state: .signedIn(email: "person@example.com"),
                models: models ? PreviewChatGPTAccount.defaultModels : [], chosen: chosen, welcome: true)
        }

        private let neverEnds: @MainActor @Sendable (URL) async -> Void = { _ in
            try? await Task.sleep(for: .seconds(3600))
        }

        @Test("signed out")
        func signedOut() async {
            snapshot(await section(PreviewChatGPTAccount()), named: "chatgpt-signed-out", height: 360)
        }

        @Test("signed in")
        func signedInSection() async {
            snapshot(await section(signedIn()), named: "chatgpt-signed-in", height: 460)
        }

        @Test("signed in with no model")
        func signedInNoModel() async {
            snapshot(await section(signedIn(chosen: nil, models: false)), named: "chatgpt-no-model", height: 460)
        }

        @Test("the user declined")
        func declined() async {
            let sheet = neverEnds
            snapshot(
                await section(PreviewChatGPTAccount(outcome: .fails(.declined))) { _ = await $0.signIn(using: sheet) },
                named: "chatgpt-declined", height: 420)
        }

        @Test("plan usage not granted")
        func planUsageNotGranted() async {
            let sheet = neverEnds
            snapshot(
                await section(PreviewChatGPTAccount(outcome: .fails(.planUsageNotGranted))) {
                    _ = await $0.signIn(using: sheet)
                }, named: "chatgpt-plan-usage-not-granted", height: 460)
        }

        @Test("the plan isn't eligible")
        func notEligible() async {
            snapshot(
                await section(PreviewChatGPTAccount(state: .signedOut(endedBecause: .planNotEligible))),
                named: "chatgpt-not-eligible", height: 420)
        }

        @Test("signed out after the session expired")
        func signedOutAfterExpiry() async {
            snapshot(
                await section(PreviewChatGPTAccount(state: .signedOut(endedBecause: .signedOut))),
                named: "chatgpt-expired", height: 420)
        }

        @Test("the welcome sheet")
        func welcome() {
            snapshot(ChatGPTWelcomeSheet(onManageUsage: {}, onContinue: {}), named: "chatgpt-welcome", height: 760)
        }

        // MARK: The cards

        private let onDevice = ProviderOffer(id: "apple", displayName: "Apple Intelligence", isOnDevice: true)

        private func card(
            _ reason: StopReason, offer: ProviderOffer? = nil, live: Bool = true, openedUsage: Bool = false
        ) -> some View {
            var card = ChatItem.StopCard(
                stop: ProviderStop(
                    providerID: .chatGPT, providerName: "ChatGPT", reason: reason, offer: offer ?? onDevice),
                isLive: live)
            card.openedManageUsage = openedUsage
            return ProviderStopCard(
                card: card,
                actions: ProviderStopActions(
                    answerWithOffer: {}, retry: {}, manageUsage: {}, signIn: {}, openSettings: {}))
        }

        private func cards(_ cards: [AnyView]) -> some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { ForEach(cards.indices, id: \.self) { cards[$0] } }.padding()
            }
        }

        @Test("every reason")
        func everyReason() {
            let reasons: [StopReason] = [
                .unavailable(.usageLimitReached), .unavailable(.signedOut), .unavailable(.planNotEligible),
                .unavailable(.serviceUnavailable), .unavailable(.missingConfiguration), .network, .rateLimited,
                .modelNotOffered, .dataMustStayOnDevice,
            ]
            snapshot(cards(reasons.map { AnyView(card($0)) }), named: "stop-reasons", height: 2700)
        }

        @Test("with no offer, and after Manage usage")
        func noOfferAndAfterManageUsage() {
            let noOffer = ChatItem.StopCard(
                stop: ProviderStop(
                    providerID: nil, providerName: "", reason: .unavailable(.turnedOffByUser), offer: nil,
                    issues: [.init(providerName: "ChatGPT", reason: .signedOut)]))
            let view = cards([
                AnyView(
                    ProviderStopCard(
                        card: noOffer,
                        actions: ProviderStopActions(
                            answerWithOffer: {}, retry: {}, manageUsage: {}, signIn: {}, openSettings: {}))),
                AnyView(card(.unavailable(.usageLimitReached), openedUsage: true)),
            ])
            snapshot(view, named: "stop-no-offer-and-after-usage", height: 760)
        }

        @Test("as a note")
        func asNote() {
            snapshot(
                cards([
                    AnyView(card(.unavailable(.usageLimitReached), live: false)), AnyView(card(.network, live: false)),
                ]),
                named: "stop-notes", height: 420)
        }

        @Test(
            "the on-device model declined: with the cloud offer and what it sends, with none, and as a note",
            .spec("providers/a-declined-warning-with-nothing-to-offer-starts-a-new-chat"),
            .spec("providers/a-cloud-offer-says-what-it-sends"))
        func onDeviceDeclined() {
            func declined(offer: ProviderOffer?, images: Bool, live: Bool = true) -> AnyView {
                AnyView(
                    ProviderStopCard(
                        card: ChatItem.StopCard(
                            stop: ProviderStop(
                                providerID: .appleOnDevice, providerName: "Apple Intelligence", reason: .declined,
                                offer: offer, involvesImages: images), isLive: live),
                        actions: ProviderStopActions(
                            answerWithOffer: {}, retry: {}, manageUsage: {}, signIn: {}, openSettings: {},
                            newChat: {})))
            }
            let cloud = ProviderOffer(id: .chatGPT, displayName: "ChatGPT", isOnDevice: false)
            snapshot(
                cards([
                    declined(offer: cloud, images: true), declined(offer: cloud, images: false),
                    declined(offer: nil, images: true), declined(offer: cloud, images: false, live: false),
                ]), named: "stop-declined", height: 1500, variants: Self.upToAX5)
        }

        @Test("the conversation stays on this device")
        func staysOnDevice() {
            let model = ChatModel(
                conversationID: UUID(), runner: PreviewTurnRunner(),
                history: [
                    ChatItem(content: .user("Summarize my diary")),
                    ChatItem(content: .assistant("Here is a summary, written on this device.")),
                ], staysOnDevice: true)
            snapshot(ChatView(model: model), named: "chat-stays-on-device", height: 520)
        }
    }
#endif
