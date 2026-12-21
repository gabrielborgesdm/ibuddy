public import Foundation
internal import IBuddyAgent
internal import IBuddyCore
internal import IBuddyDesignSystem
internal import IBuddyPluginSDK
internal import IBuddyServices
internal import Observation
internal import SwiftUI

// The cards of a turn that stopped, and signing in to ChatGPT from them.

extension ChatModel {
    /// What the offered provider is called on its button, and whether it is on-device.
    func stopCard(_ id: UUID) -> ChatItem.StopCard? {
        guard let item = items.first(where: { $0.id == id }), case .stop(let card) = item.content, card.isLive else {
            return nil
        }
        return card
    }

    func update(_ id: UUID, _ change: (inout ChatItem.StopCard) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }), case .stop(var card) = items[index].content else {
            return
        }
        change(&card)
        items[index].content = .stop(card)
    }

    func retireStops() {
        for item in items { update(item.id) { $0.isLive = false } }
    }

    /// Answers the stopped turn with the provider the card offered.
    public func answerWithOffer(_ id: UUID) {
        guard let card = stopCard(id), let offer = card.stop.offer else { return }
        resume(id, with: offer.id, card: card)
    }

    /// Asks the provider that stopped the turn to answer it again.
    ///
    /// When no provider could serve, the message is routed again, so whichever provider was fixed answers it.
    public func retryStop(_ id: UUID) {
        guard let card = stopCard(id) else { return }
        resume(id, with: card.stop.noProviderCanServe ? nil : card.stop.providerID, card: card)
    }

    private func resume(_ id: UUID, with provider: ProviderID?, card: ChatItem.StopCard) {
        guard !isStreaming else { return }
        if card.stop.reason == .dataMustStayOnDevice, let provider, card.stop.offer?.id == provider,
            card.stop.offer?.isOnDevice == true
        {
            staysOnDevice = true
        }
        answeringStop = id
        begin(
            runner.resume(conversationID, surface: surface, deadline: nil, confirmations: nil, provider: provider),
            resuming: true)
    }

    /// Opens ChatGPT's usage settings from a card, and adds Retry to it.
    public func manageUsage(_ id: UUID) {
        guard stopCard(id) != nil else { return }
        update(id) { $0.openedManageUsage = true }
        Task { await chatGPT?.manageUsage() }
    }

    /// Signs in from a card.
    ///
    /// When it works, and the welcome sheet has been dealt with, ChatGPT answers the turn.
    public func signIn(_ id: UUID, using present: @escaping @MainActor @Sendable (URL) async -> Void) async {
        guard stopCard(id) != nil, let chatGPT, await chatGPT.signIn(using: present) else { return }
        if chatGPT.showsWelcome {
            awaitingWelcomeFor = id
        } else {
            answerWithChatGPT(id)
        }
    }

    /// Whether the welcome sheet should show over the conversation: the user signed in from a card and hasn't
    /// seen it yet.
    public var showsWelcome: Bool { awaitingWelcomeFor != nil && (chatGPT?.showsWelcome ?? false) }

    /// The user tapped Continue on the welcome sheet.
    public func continueFromWelcome() async {
        await chatGPT?.continueFromWelcome()
        guard let id = awaitingWelcomeFor else { return }
        awaitingWelcomeFor = nil
        answerWithChatGPT(id)
    }

    /// Opens the usage page from the welcome sheet.
    public func manageUsageFromWelcome() {
        Task { await chatGPT?.manageUsage() }
    }

    /// The welcome sheet was closed without Continue: the card stays as it was.
    public func dismissWelcome() {
        awaitingWelcomeFor = nil
        chatGPT?.showsWelcome = false
    }

    private func answerWithChatGPT(_ id: UUID) {
        guard let card = stopCard(id) else { return }
        resume(id, with: .chatGPT, card: card)
    }

    func removeError() {
        if let last = items.last, case .error = last.content { items.removeLast() }
    }
}
