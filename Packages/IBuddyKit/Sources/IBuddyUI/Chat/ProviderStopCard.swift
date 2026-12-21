internal import IBuddyAgent
internal import IBuddyCore
internal import IBuddyDesignSystem
public import SwiftUI

/// What a card offers to fix a stop, apart from answering with another provider.
enum StopFix: Hashable {
    /// Open ChatGPT's usage settings.
    case manageUsage
    /// Sign in to ChatGPT.
    case signIn
    /// Ask the same provider again.
    case retry
    /// Open Settings → Providers.
    case openSettings
    /// Start a new conversation: the same one would be declined again.
    case newChat

    /// The fix for `reason`, or `nil` when its message already says what to do.
    static func of(_ reason: StopReason) -> Self? {
        switch reason {
        case .unavailable(let why):
            switch why {
            case .usageLimitReached: .manageUsage
            case .signedOut: .signIn
            case .serviceUnavailable, .modelNotReady, .modelNotOffered: .retry
            case .missingConfiguration: .openSettings
            case .planNotEligible, .turnedOffByUser, .deviceNotEligible: nil
            }
        case .network, .rateLimited, .modelNotOffered: .retry
        case .declined: .newChat
        case .dataMustStayOnDevice, .cannotReadImages, .noModelCanReadImages, .tooManyImages: nil
        }
    }
}

extension ProviderStop {
    /// Whether nothing can serve the turn: nothing is offered, and every other provider has an issue.
    ///
    /// Retry then routes the message again, so whichever provider the user fixed answers it.
    ///
    /// A stop about images or a declined turn never counts: Retry would rebuild the same message and stop again.
    var noProviderCanServe: Bool {
        switch reason {
        case .declined, .cannotReadImages, .noModelCanReadImages, .tooManyImages: false
        default: offer == nil && (providerID == nil || !issues.isEmpty)
        }
    }
}

/// The actions of a stop's card.
struct ProviderStopActions {
    var answerWithOffer: () -> Void
    var retry: () -> Void
    var manageUsage: () -> Void
    var signIn: () -> Void
    var openSettings: () -> Void
    /// Starts a new conversation.
    ///
    /// Without one, a declined card would have nothing to do.
    var newChat: () -> Void = {}
}

/// Says that a provider couldn't serve a turn, why, and what the user can do, in the conversation.
///
/// Once the turn is answered, or the user sends another message, it shrinks to a note.
struct ProviderStopCard: View {
    let card: ChatItem.StopCard
    let actions: ProviderStopActions

    private var stop: ProviderStop { card.stop }

    var body: some View {
        if card.isLive { live } else { note }
    }

    // MARK: Live

    private var live: some View {
        IBCard(title: title, systemImage: "exclamationmark.triangle") {
            Text(stop.message).font(.body).fixedSize(horizontal: false, vertical: true)
            ForEach(stop.issues, id: \.self) { issue in
                Text("\(issue.providerName): \(issue.reason.userMessage)")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: Spacing.s) {
                ForEach(buttons, id: \.self) { button in
                    actionButton(button)
                    if button == .offer, let disclosure = offerDisclosure {
                        Text(disclosure)
                            .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("stop.offer.disclosure")
                    }
                }
            }
            .controlSize(.large)
        }
    }

    @ViewBuilder
    private func actionButton(_ button: CardButton) -> some View {
        let base = Button {
            perform(button)
        } label: {
            Text(label(of: button)).frame(maxWidth: .infinity)
        }
        if isPrimary(button) {
            base.buttonStyle(.borderedProminent).tint(IBColor.brandTint)
                .accessibilityHint(Text(hint(of: button))).accessibilityIdentifier(identifier(of: button))
        } else {
            base.buttonStyle(.bordered).tint(IBColor.brandTint)
                .accessibilityHint(Text(hint(of: button))).accessibilityIdentifier(identifier(of: button))
        }
    }

    /// What choosing the offered cloud model sends, for a declined turn: the whole conversation goes to that model.
    ///
    /// It is said under the button because the offer is a choice to send data that stayed on the device so far.
    var offerDisclosure: String? {
        guard stop.reason == .declined, let offer = stop.offer, !offer.isOnDevice else { return nil }
        let destination =
            offer.id == .chatGPT ? String(localized: "chat.sentTo.chatGPT", bundle: .module) : offer.displayName
        return String(localized: "stop.offer.sends \(destination)", bundle: .module)
    }

    private var title: String {
        stop.providerName.isEmpty
            ? String(localized: "stop.title.none", bundle: .module)
            : String(localized: "stop.title \(stop.providerName)", bundle: .module)
    }

    enum CardButton: Hashable {
        case offer
        case fix(StopFix)
        case retryAfterUsage
    }

    /// The buttons, in the order shown.
    ///
    /// A usage limit puts Manage usage first, as OpenAI's guidelines ask.
    var buttons: [CardButton] {
        if stop.noProviderCanServe { return buttonsWithNoProvider }
        var result: [CardButton] = []
        let fix = StopFix.of(stop.reason)
        let offer: CardButton? = stop.offer == nil ? nil : .offer
        if fix == .manageUsage {
            result.append(.fix(.manageUsage))
            if let offer { result.append(offer) }
            if card.openedManageUsage, stop.providerID != nil { result.append(.retryAfterUsage) }
        } else {
            if let offer { result.append(offer) }
            if let fix, fix != .retry || stop.providerID != nil { result.append(.fix(fix)) }
        }
        return result
    }

    /// When no provider can serve: each provider's fix once, in order, then Retry, which routes the message again.
    private var buttonsWithNoProvider: [CardButton] {
        var result: [CardButton] = []
        let reasons = (stop.providerID == nil ? [] : [stop.reason]) + stop.issues.map { .unavailable($0.reason) }
        for reason in reasons {
            guard let fix = StopFix.of(reason), fix != .retry, !result.contains(.fix(fix)) else { continue }
            result.append(.fix(fix))
        }
        result.append(.fix(.retry))
        return result
    }

    private func isPrimary(_ button: CardButton) -> Bool { button == buttons.first }

    private func perform(_ button: CardButton) {
        switch button {
        case .offer: actions.answerWithOffer()
        case .retryAfterUsage, .fix(.retry): actions.retry()
        case .fix(.manageUsage): actions.manageUsage()
        case .fix(.signIn): actions.signIn()
        case .fix(.openSettings): actions.openSettings()
        case .fix(.newChat): actions.newChat()
        }
    }

    private func label(of button: CardButton) -> String {
        switch button {
        case .offer:
            guard let offer = stop.offer else { return "" }
            return offer.isOnDevice
                ? String(localized: "stop.answerOnDevice", bundle: .module)
                : String(localized: "stop.answerWith \(offer.displayName)", bundle: .module)
        case .retryAfterUsage, .fix(.retry): return String(localized: "stop.retry", bundle: .module)
        case .fix(.manageUsage): return String(localized: "chatgpt.manageUsage", bundle: .module)
        case .fix(.signIn): return String(localized: "stop.signIn", bundle: .module)
        case .fix(.openSettings): return String(localized: "stop.openSettings", bundle: .module)
        case .fix(.newChat): return String(localized: "stop.newChat", bundle: .module)
        }
    }

    private func hint(of button: CardButton) -> String {
        switch button {
        case .offer: String(localized: "stop.offer.hint", bundle: .module)
        case .retryAfterUsage, .fix(.retry): String(localized: "stop.retry.hint", bundle: .module)
        case .fix(.manageUsage): String(localized: "chatgpt.manageUsage.hint", bundle: .module)
        case .fix(.signIn): String(localized: "chatgpt.signIn.hint", bundle: .module)
        case .fix(.openSettings): String(localized: "stop.openSettings.hint", bundle: .module)
        case .fix(.newChat): String(localized: "stop.newChat.hint", bundle: .module)
        }
    }

    private func identifier(of button: CardButton) -> String {
        switch button {
        case .offer: "stop.offer"
        case .retryAfterUsage, .fix(.retry): "stop.retry"
        case .fix(.manageUsage): "stop.manageUsage"
        case .fix(.signIn): "stop.signIn"
        case .fix(.openSettings): "stop.openSettings"
        case .fix(.newChat): "stop.newChat"
        }
    }

    // MARK: Note

    private var note: some View {
        Label(stop.message, systemImage: "info.circle")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("stop.note")
    }
}
