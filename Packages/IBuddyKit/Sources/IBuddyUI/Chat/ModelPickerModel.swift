public import Foundation
public import IBuddyAgent
public import IBuddyCore
public import IBuddyServices
public import Observation

/// The model menu in a conversation's title: which model the conversation uses, what each one can do, and the
/// choice.
///
/// The title shows the conversation's model by name, with where it runs under it, or the problem that stops it
/// from answering. The menu lists the on-device model and each ChatGPT model, marks what a draft's images need,
/// and saves the choice with the conversation.
@Observable @MainActor
public final class ModelPickerModel {
    /// A mark on a menu row.
    ///
    /// A row shows one, the most important.
    public enum Mark: Hashable, Sendable {
        /// The model can't be chosen now, with the reason in a few words.
        case unavailable(String)
        /// The conversation's saved model that the account doesn't offer anymore. It keeps its checkmark.
        case noLongerOffered
        /// The draft has images and this model can't see them.
        case cannotSeeImages
        /// The draft has more images than this model takes.
        case takes(Int)
        /// The model has no room for images at all.
        case noRoomForImages
    }

    /// One row of the menu.
    public struct Row: Identifiable, Hashable, Sendable {
        /// The model's ID.
        public let id: String
        /// The model's display name.
        ///
        /// VoiceOver reads the mark and "selected" after it.
        public let title: String
        /// What choosing it saves.
        public let choice: ModelChoice
        /// Whether it is the conversation's model.
        public let isSelected: Bool
        /// The most important mark, if any.
        public let mark: Mark?

        /// Whether the row can be chosen.
        ///
        /// A model that is unavailable or no longer offered can't.
        public var isEnabled: Bool {
            switch mark {
            case .unavailable, .noLongerOffered: false
            case .cannotSeeImages, .takes, .noRoomForImages, nil: true
            }
        }

        /// What the mark says.
        public var markText: String? {
            switch mark {
            case .unavailable(let reason): reason
            case .noLongerOffered: UnavailableReason.modelNotOffered.shortMessage
            case .cannotSeeImages: String(localized: "model.mark.cannotSee", bundle: .module)
            case .takes(let count): String(localized: "model.mark.takes \(count)", bundle: .module)
            case .noRoomForImages: String(localized: "model.mark.noRoom", bundle: .module)
            case nil: nil
            }
        }
    }

    /// What the menu lists.
    public struct Menu: Hashable, Sendable {
        /// The on-device model.
        public var onDevice: Row?
        /// ChatGPT models, the conversation's own first when the account no longer offers it.
        public var chatGPT: [Row]
        /// ChatGPT models beyond the first few, in a submenu.
        public var more: [Row]
        /// What moving to ChatGPT sends, when the conversation is on the device.
        public var chatGPTFooter: String?
    }

    /// How many ChatGPT models show before the rest go in a "More models" submenu.
    static let visibleModels = 5

    private let conversationID: UUID
    private let routing: any ConversationRouting
    private let store: ConversationStore
    private let account: (any ChatGPTAccountControlling)?
    private var refreshing: Task<Void, Never>?

    /// What the conversation's routing is now.
    public private(set) var snapshot: RoutingSnapshot?
    /// The models the plan offers.
    public private(set) var chatGPTModels: [RemoteModel] = []
    private var refusedSlugs: Set<String> = []
    private var knownSlugs: Set<String> = []

    /// How many images the draft has, for the marks.
    public var draftImageCount = 0

    /// Creates the picker for a conversation.
    ///
    /// - Parameters:
    ///   - conversationID: The conversation.
    ///   - routing: Says which model the conversation uses and what each provider can do.
    ///   - store: Where the choice is saved.
    ///   - account: The ChatGPT account, for the models it offers, or `nil` when there is none.
    public init(
        conversationID: UUID, routing: any ConversationRouting, store: ConversationStore,
        account: (any ChatGPTAccountControlling)? = nil
    ) {
        self.conversationID = conversationID
        self.routing = routing
        self.store = store
        self.account = account
    }

    // MARK: Reading

    /// Reads everything now, then again each time the ChatGPT account signs in or out, until the task is cancelled.
    ///
    /// A sign-in finished in Settings while the conversation is open shows in its menu without reopening it. The
    /// account publishes after it has read the model list, so the menu gets the models too.
    public func follow() async {
        await refresh()
        guard let account else { return }
        for await _ in await account.stateUpdates() {
            await refresh()
        }
    }

    /// Reads the conversation's routing and the model list again.
    public func refresh() async {
        snapshot = await routing.snapshot(for: conversationID)
        if let account {
            chatGPTModels = await account.availableModels()
            var refused: Set<String> = []
            var known: Set<String> = []
            var slugs = Set(chatGPTModels.map(\.id))
            if let slug = snapshot?.model?.modelID { slugs.insert(slug) }
            for slug in slugs {
                known.insert(slug)
                if await !account.isModelOffered(slug) { refused.insert(slug) }
            }
            refusedSlugs = refused
            knownSlugs = known
        }
    }

    /// The conversation's model.
    public var current: ModelChoice {
        snapshot?.model ?? ModelChoice(providerID: ProviderID.appleOnDevice.rawValue)
    }

    private var isOnDevice: Bool { current.providerID == ProviderID.appleOnDevice.rawValue }

    private func status(of providerID: String) -> ProviderStatus? {
        snapshot?.statuses.first { $0.id.rawValue == providerID }
    }

    private var staysOnDevice: Bool { snapshot?.configuration.staysOnDevice ?? false }

    private func isNoLongerOffered(_ choice: ModelChoice) -> Bool {
        guard choice.providerID == ProviderID.chatGPT.rawValue, let slug = choice.modelID else { return false }
        return refusedSlugs.contains(slug) || (!chatGPTModels.isEmpty && !chatGPTModels.contains { $0.id == slug })
    }

    // MARK: The title

    /// The name in the title: "Apple Intelligence" on the device, or the ChatGPT model's name.
    public var title: String {
        if isOnDevice { return String(localized: "model.title.onDevice", bundle: .module) }
        let listed = chatGPTModels.first { $0.id == current.modelID }?.displayName
        return listed ?? current.displayName ?? current.modelID
            ?? String(localized: "model.title.chatGPT", bundle: .module)
    }

    /// What the title says under the name: why the model can't answer, or where it runs.
    public var subtitle: String {
        if let problem { return problem }
        return isOnDevice
            ? String(localized: "model.subtitle.onDevice", bundle: .module)
            : String(localized: "model.subtitle.chatGPT", bundle: .module)
    }

    /// Why the conversation's model can't answer right now, in a few words, or `nil`.
    public var problem: String? {
        if case .unavailable(let reason)? = status(of: current.providerID)?.availability { return reason.shortMessage }
        if isNoLongerOffered(current) { return UnavailableReason.modelNotOffered.shortMessage }
        return nil
    }

    // MARK: The menu

    /// What the menu lists, with each row's mark.
    public var menu: Menu {
        let onDevice = status(of: ProviderID.appleOnDevice.rawValue).map { status in
            row(
                id: "device", title: String(localized: "model.title.onDevice", bundle: .module),
                choice: ModelChoice(providerID: ProviderID.appleOnDevice.rawValue), status: status)
        }
        let chatGPTStatus = status(of: ProviderID.chatGPT.rawValue)
        var chatGPT: [Row] = []
        if let chatGPTStatus {
            // A saved model the account doesn't list anymore is still shown, so the user sees what is wrong.
            if !isOnDevice, isNoLongerOffered(current), !chatGPTModels.contains(where: { $0.id == current.modelID }) {
                chatGPT.append(
                    Row(
                        id: "gone", title: title, choice: current, isSelected: true,
                        mark: mark(for: current, status: chatGPTStatus, isSelected: true) ?? .noLongerOffered))
            }
            if chatGPTModels.isEmpty {
                chatGPT.append(
                    row(
                        id: "chatgpt", title: String(localized: "model.title.chatGPT", bundle: .module),
                        choice: ModelChoice(providerID: ProviderID.chatGPT.rawValue), status: chatGPTStatus))
            }
            for model in chatGPTModels {
                chatGPT.append(
                    row(
                        id: model.id, title: model.displayName,
                        choice: ModelChoice(
                            providerID: ProviderID.chatGPT.rawValue, modelID: model.id, displayName: model.displayName),
                        status: chatGPTStatus))
            }
        }
        let leading = chatGPT.count > Self.visibleModels ? Array(chatGPT.prefix(Self.visibleModels)) : chatGPT
        let rest = chatGPT.count > Self.visibleModels ? Array(chatGPT.dropFirst(Self.visibleModels)) : []
        let footer =
            isOnDevice && !staysOnDevice && chatGPTStatus != nil
            ? String(localized: "model.footer.sentToOpenAI", bundle: .module) : nil
        return Menu(onDevice: onDevice, chatGPT: leading, more: rest, chatGPTFooter: footer)
    }

    /// One row, with the most important mark it earns.
    ///
    /// The unavailable reason comes first, then "no longer offered", then what the draft's images need.
    private func row(id: String, title: String, choice: ModelChoice, status: ProviderStatus) -> Row {
        let isSelected = choice.providerID == current.providerID && choice.modelID == current.modelID
        return Row(
            id: id, title: title, choice: choice, isSelected: isSelected,
            mark: mark(for: choice, status: status, isSelected: isSelected))
    }

    private func mark(for choice: ModelChoice, status: ProviderStatus, isSelected: Bool) -> Mark? {
        if case .unavailable(let reason) = status.availability { return .unavailable(reason.shortMessage) }
        if staysOnDevice && !status.isOnDevice {
            return .unavailable(String(localized: "model.mark.staysOnDevice", bundle: .module))
        }
        if isSelected && isNoLongerOffered(choice) { return .noLongerOffered }
        guard draftImageCount > 0 else { return nil }
        guard status.supportsVision else { return .cannotSeeImages }
        if let limit = status.maxImagesPerMessage, draftImageCount > limit {
            return limit == 0 ? .noRoomForImages : .takes(limit)
        }
        return nil
    }

    // MARK: Choosing

    /// Saves `choice` as the conversation's model.
    ///
    /// The streaming answer, if there is one, keeps its own.
    public func select(_ choice: ModelChoice) async {
        try? await store.setModel(choice, for: conversationID)
        await refresh()
    }

    /// Whether choosing `choice` would send an on-device conversation's messages and attachments to OpenAI.
    public func movesToCloud(_ choice: ModelChoice) -> Bool {
        isOnDevice && choice.providerID != ProviderID.appleOnDevice.rawValue
    }

    /// The ChatGPT model to switch to from a notice: the conversation's, or the one chosen in Settings.
    public func chatGPTChoice() -> ModelChoice? {
        guard let settings = snapshot?.settingsModels[.chatGPT] else { return nil }
        let name = chatGPTModels.first { $0.id == settings.modelID }?.displayName ?? settings.displayName
        return ModelChoice(providerID: settings.providerID, modelID: settings.modelID, displayName: name)
    }
}
