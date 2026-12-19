internal import Foundation
public import IBuddyAgent
internal import IBuddyCore
public import IBuddyDesignSystem
public import IBuddyServices

// MARK: What the routing says

extension ComposerAttachmentsModel {

    /// What sending the draft would do.
    public var preview: RoutingPreview? {
        picker.snapshot?.preview(imageCount: imageCount)
    }

    /// What the composer says about the images, from the routing preview, or `nil`.
    private var stateNotice: (content: ComposerNoticeContent, proposal: ModelChoice?)? {
        guard imageCount > 0, let preview, let snapshot = picker.snapshot else { return nil }
        let name = picker.title
        switch preview {
        case .serves: return nil
        case .moves(let provider):
            let target = snapshot.settingsModels[provider.id]?.displayName ?? provider.displayName
            return (
                ComposerNoticeContent(
                    message: String(format: String(localized: "notice.moves", bundle: .module), target),
                    symbol: "arrow.triangle.swap",
                    priority: .state, id: "state.moves"), nil
            )
        case .stops(let reason, let offer):
            let target = offer.map { switchChoice(for: $0) }
            let actionTitle = target.map {
                String(format: String(localized: "notice.switch", bundle: .module), $0.displayName ?? name)
            }
            switch reason {
            case .cannotReadImages:
                return (
                    ComposerNoticeContent(
                        message: String(format: String(localized: "notice.cannotSee", bundle: .module), name),
                        symbol: "photo", actionTitle: actionTitle, priority: .state, id: "state.cannotSee"), target
                )
            case .noModelCanReadImages:
                return (
                    ComposerNoticeContent(
                        message: String(localized: "notice.noModelCanSee", bundle: .module), symbol: "photo",
                        priority: .state, id: "state.noModel"), nil
                )
            case .tooManyImages(let limit):
                let excess = imageCount - limit
                let message: String
                if limit == 0 {
                    message = String(format: String(localized: "notice.noRoom", bundle: .module), name)
                } else if let target {
                    message = String(
                        format: String(localized: "notice.tooMany.switch", bundle: .module), name, Self.images(limit),
                        excess, target.displayName ?? name)
                } else {
                    message = String(
                        format: String(localized: "notice.tooMany", bundle: .module), name, Self.images(limit), excess)
                }
                return (
                    ComposerNoticeContent(
                        message: message, symbol: "photo", actionTitle: actionTitle, priority: .state,
                        id: "state.tooMany"), target
                )
            default: return nil
            }
        }
    }

    /// The model a notice's switch action moves the conversation to.
    private func switchChoice(for offer: ProviderOffer) -> ModelChoice {
        if offer.id == .chatGPT, let choice = picker.chatGPTChoice() { return choice }
        if offer.isOnDevice {
            return ModelChoice(
                providerID: offer.id.rawValue, displayName: String(localized: "model.title.onDevice", bundle: .module))
        }
        return ModelChoice(providerID: offer.id.rawValue, displayName: offer.displayName)
    }

    /// A key that changes when the draft's images or the conversation's model do, so a dismissed notice comes back.
    private var draftKey: String { "\(imageCount)|\(picker.current.providerID)|\(picker.current.modelID ?? "")" }

    /// The notice to show: an event first, else a state notice the user hasn't dismissed.
    public var notice: ComposerNoticeContent? {
        if let eventNotice { return eventNotice }
        guard let state = stateNotice, dismissedStateKey != "\(state.content.id)|\(draftKey)" else { return nil }
        return state.content
    }

    /// Why Send is disabled, from the routing: no model can take the draft's images.
    public var sendBlockedHint: String? {
        guard imageCount > 0, case .stops(let reason, let offer)? = preview, offer == nil else { return nil }
        switch reason {
        case .cannotReadImages, .noModelCanReadImages:
            return String(localized: "send.hint.removeImages", bundle: .module)
        case .tooManyImages(let limit):
            let excess = max(imageCount - limit, 1)
            return String(localized: "send.hint.removeCount \(excess)", bundle: .module)
        default: return nil
        }
    }

    /// What Send's hint says while it is enabled: that sending will stop.
    public var sendHint: String? {
        guard imageCount > 0, case .stops(let reason, let offer)? = preview, offer != nil else { return nil }
        let name = picker.title
        switch reason {
        case .cannotReadImages: return String(format: String(localized: "send.hint.cannotSee", bundle: .module), name)
        case .tooManyImages: return String(format: String(localized: "send.hint.tooMany", bundle: .module), name)
        default: return nil
        }
    }

    // MARK: Notices

    /// Dismisses the notice.
    ///
    /// A state notice stays away until the images or the model change.
    public func dismissNotice() {
        if eventNotice != nil {
            eventNotice = nil
        } else if let state = stateNotice {
            dismissedStateKey = "\(state.content.id)|\(draftKey)"
        }
    }

    /// The notice's action: open Settings, or switch the conversation's model.
    public func performNoticeAction() {
        if eventNotice?.id == "event.cameraOff" {
            openSettings()
            return
        }
        guard let choice = stateNotice?.proposal else { return }
        proposeSwitch(to: choice)
    }

    /// Switches the conversation to `choice`, after the user confirms when it moves an on-device conversation to
    /// OpenAI.
    public func proposeSwitch(to choice: ModelChoice) {
        let proposal = SwitchProposal(choice: choice, needsConfirmation: picker.movesToCloud(choice))
        if proposal.needsConfirmation {
            pendingSwitch = proposal
        } else {
            Task { await picker.select(choice) }
        }
    }

    /// The user confirmed the pending switch.
    public func confirmSwitch() {
        guard let proposal = pendingSwitch else { return }
        pendingSwitch = nil
        Task { await picker.select(proposal.choice) }
    }

    // MARK: Event notices

    enum Event { case limit, unsupported, tooLarge, cameraOff }

    func event(_ event: Event) {
        let key: String
        var action: String?
        var symbol = "exclamationmark.circle"
        switch event {
        case .limit: key = "notice.limit"
        case .unsupported: key = "notice.unsupported"
        case .tooLarge: key = "notice.tooLarge"
        case .cameraOff:
            key = "notice.cameraOff"
            action = String(localized: "action.openSettings", bundle: .module)
            symbol = "camera"
        }
        eventNotice = ComposerNoticeContent(
            message: String(localized: String.LocalizationValue(key), bundle: .module), symbol: symbol,
            actionTitle: action, priority: .event, id: "event.\(event)")
    }
}
