#if DEBUG
    import IBuddyAgent
    import IBuddyCore
    import IBuddyServices
    import SwiftUI

    /// A conversation whose routing is as scripted, for previews of the title menu.
    private struct PreviewRouting: ConversationRouting {
        let snapshot: RoutingSnapshot
        func snapshot(for _: UUID) async -> RoutingSnapshot { snapshot }
    }

    private func status(
        _ id: ProviderID, _ name: String, onDevice: Bool, vision: Bool = false, maxImages: Int? = nil,
        _ availability: ProviderAvailability = .available
    ) -> ProviderStatus {
        ProviderStatus(
            id: id, displayName: name, isOnDevice: onDevice, availability: availability, supportsVision: vision,
            maxImagesPerMessage: vision ? maxImages : nil, contextWindow: 8_192)
    }

    @MainActor
    private func titleMenu(
        model: ModelChoice, statuses: [ProviderStatus], images: Int = 0, staysOnDevice: Bool = false,
        models: [RemoteModel] = PreviewChatGPTAccount.defaultModels
    ) -> some View {
        let picker = ModelPickerModel(
            conversationID: UUID(),
            routing: PreviewRouting(
                snapshot: RoutingSnapshot(
                    configuration: RoutingConfiguration(
                        defaultProviderID: ProviderID(model.providerID), staysOnDevice: staysOnDevice),
                    statuses: statuses, model: model, cloudAllowed: !staysOnDevice)),
            store: (try? PersistenceStack(storeURL: nil))?.conversations ?? unreachableStore(),
            account: PreviewChatGPTAccount(state: .signedIn(email: "person@example.com"), models: models))
        picker.draftImageCount = images
        return NavigationStack {
            ChatView(model: ChatModel(conversationID: UUID(), runner: PreviewTurnRunner()))
                .modelPickerTitle(picker, openProviderSettings: {})
        }
    }

    private func unreachableStore() -> ConversationStore {
        preconditionFailure("An in-memory store can't fail to open.")
    }

    private let device = ModelChoice(providerID: ProviderID.appleOnDevice.rawValue)
    private let luna = ModelChoice(
        providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-6-luna", displayName: "GPT-6 Luna")

    private var available: [ProviderStatus] {
        [
            status(.appleOnDevice, "Apple Intelligence", onDevice: true),
            status(.chatGPT, "ChatGPT", onDevice: false, vision: true, maxImages: 100),
        ]
    }

    private var signedOut: [ProviderStatus] {
        [
            status(.appleOnDevice, "Apple Intelligence", onDevice: true),
            status(.chatGPT, "ChatGPT", onDevice: false, vision: true, .unavailable(.signedOut)),
        ]
    }

    #Preview("Title: on-device") { titleMenu(model: device, statuses: available) }
    #Preview("Title: ChatGPT") { titleMenu(model: luna, statuses: available) }
    #Preview("Title: signed out") { titleMenu(model: luna, statuses: signedOut) }
    #Preview("Title: no longer offered") {
        titleMenu(
            model: ModelChoice(
                providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-retired", displayName: "GPT Retired"),
            statuses: available)
    }
    #Preview("Title: stays on-device") { titleMenu(model: device, statuses: available, staysOnDevice: true) }
    #Preview("Title: image attached") { titleMenu(model: device, statuses: available, images: 3) }
    #Preview("Title: too many images") {
        titleMenu(
            model: device,
            statuses: [
                status(.appleOnDevice, "Apple Intelligence", onDevice: true, vision: true, maxImages: 2),
                status(.chatGPT, "ChatGPT", onDevice: false, vision: true, maxImages: 100),
            ], images: 5)
    }
    #Preview("Title: marks and a problem") { titleMenu(model: device, statuses: signedOut, images: 3) }
    #Preview("Title: many models") {
        titleMenu(
            model: luna, statuses: available,
            models: (1...8).map { RemoteModel(id: "gpt-\($0)", displayName: "GPT \($0)") })
    }
#endif
