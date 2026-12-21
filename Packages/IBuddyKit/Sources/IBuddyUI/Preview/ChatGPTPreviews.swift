#if DEBUG
    import IBuddyCore
    import IBuddyServices
    import SwiftUI

    /// The ChatGPT section in one state, reached the way the app reaches it.
    @MainActor
    private func section(
        _ account: PreviewChatGPTAccount, then action: (@MainActor (ChatGPTSettingsModel) async -> Void)? = nil
    ) -> some View {
        let model = ChatGPTSettingsModel(account: account, openURL: { _ in })
        return Form { ChatGPTSettingsSection(model: model) }
            .task {
                await model.load()
                await action?(model)
            }
    }

    private func signedIn(chosen: String? = "gpt-6-luna", models: Bool = true) -> PreviewChatGPTAccount {
        PreviewChatGPTAccount(
            state: .signedIn(email: "person@example.com"), models: models ? PreviewChatGPTAccount.defaultModels : [],
            chosen: chosen, welcome: true)
    }

    #Preview("ChatGPT signed out") { section(PreviewChatGPTAccount()) }

    #Preview("ChatGPT signing in") {
        section(PreviewChatGPTAccount(callback: nil)) { model in
            await model.signIn { _ in try? await Task.sleep(for: .seconds(3600)) }
        }
    }

    #Preview("ChatGPT signed in") { section(signedIn()) }

    #Preview("ChatGPT signed in, no model") { section(signedIn(chosen: nil, models: false)) }

    #Preview("ChatGPT declined") {
        section(PreviewChatGPTAccount(outcome: .fails(.declined))) {
            await $0.signIn { _ in try? await Task.sleep(for: .seconds(3600)) }
        }
    }

    #Preview("ChatGPT plan usage not granted") {
        section(PreviewChatGPTAccount(outcome: .fails(.planUsageNotGranted))) {
            await $0.signIn { _ in try? await Task.sleep(for: .seconds(3600)) }
        }
    }

    #Preview("ChatGPT not eligible") {
        section(PreviewChatGPTAccount(state: .signedOut(endedBecause: .planNotEligible)))
    }

    #Preview("ChatGPT signed out after expiry") {
        section(PreviewChatGPTAccount(state: .signedOut(endedBecause: .signedOut)))
    }

    #Preview("ChatGPT welcome") {
        ChatGPTWelcomeSheet(onManageUsage: {}, onContinue: {})
    }
#endif

#if DEBUG
    import IBuddyAgent

    private let onDevice = ProviderOffer(id: "apple", displayName: "Apple Intelligence", isOnDevice: true)
    private let chatGPT = ProviderOffer(id: .chatGPT, displayName: "ChatGPT", isOnDevice: false)

    @MainActor
    private func card(
        _ reason: StopReason, from name: String = "ChatGPT", offer: ProviderOffer? = onDevice,
        issues: [RoutingFailure.Issue] = [], live: Bool = true, openedUsage: Bool = false, images: Bool = false
    ) -> some View {
        var card = ChatItem.StopCard(
            stop: ProviderStop(
                providerID: .chatGPT, providerName: name, reason: reason, offer: offer, issues: issues,
                involvesImages: images), isLive: live)
        card.openedManageUsage = openedUsage
        return ProviderStopCard(
            card: card,
            actions: ProviderStopActions(
                answerWithOffer: {}, retry: {}, manageUsage: {}, signIn: {}, openSettings: {}, newChat: {}))
    }

    #Preview("Stops: the on-device model declined") {
        ScrollView {
            VStack(spacing: 16) {
                // With a cloud model to offer: the button, and under it what choosing it sends.
                card(.declined, from: "Apple Intelligence", offer: chatGPT, images: true)
                card(.declined, from: "Apple Intelligence", offer: chatGPT)
                // Nothing to offer: New Chat is the way out.
                card(.declined, from: "Apple Intelligence", offer: nil, images: true)
                // After the user went on.
                card(.declined, from: "Apple Intelligence", offer: chatGPT, live: false)
            }
            .padding()
        }
    }

    #Preview("Stops: ChatGPT reasons") {
        ScrollView {
            VStack(spacing: 16) {
                card(.unavailable(.usageLimitReached))
                card(.unavailable(.usageLimitReached), openedUsage: true)
                card(.unavailable(.signedOut))
                card(.unavailable(.planNotEligible))
                card(.unavailable(.serviceUnavailable))
                card(.unavailable(.missingConfiguration))
                card(.network)
                card(.rateLimited)
                card(.modelNotOffered)
                card(.dataMustStayOnDevice)
            }
            .padding()
        }
    }

    #Preview("Stops: on-device reasons and offers") {
        ScrollView {
            VStack(spacing: 16) {
                card(.unavailable(.turnedOffByUser), from: "Apple Intelligence", offer: chatGPT)
                card(.unavailable(.deviceNotEligible), from: "Apple Intelligence", offer: chatGPT)
                card(.unavailable(.modelNotReady), from: "Apple Intelligence", offer: chatGPT)
                card(
                    .unavailable(.turnedOffByUser), from: "Apple Intelligence", offer: nil,
                    issues: [.init(providerName: "ChatGPT", reason: .signedOut)])
                card(
                    .dataMustStayOnDevice, offer: nil,
                    issues: [.init(providerName: "Apple Intelligence", reason: .deviceNotEligible)])
            }
            .padding()
        }
    }

    #Preview("Stops: as notes") {
        VStack(alignment: .leading, spacing: 16) {
            card(.unavailable(.usageLimitReached), live: false)
            card(.network, live: false)
        }
        .padding()
    }
#endif
