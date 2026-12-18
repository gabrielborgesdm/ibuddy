/// An error that has a message the user can read.
public protocol UserPresentableError: Error {
    /// What to tell the user, localized.
    var userMessage: String { get }
}

extension ProviderError: UserPresentableError {}

/// Why a turn couldn't start or finish, other than a provider failing.
public enum TurnError: Error, Sendable, Hashable, UserPresentableError {
    /// The conversation already has a running turn.
    case conversationBusy
    /// A stopped turn was continued, but its warning is no longer waiting: the turn was answered, or the user
    /// sent another message.
    case nothingToResume

    public var userMessage: String {
        switch self {
        case .conversationBusy: localized("turn.error.busy")
        case .nothingToResume: localized("turn.error.nothingToResume")
        }
    }
}

/// The message to show the user for `error`.
public func userMessage(for error: any Error) -> String {
    (error as? any UserPresentableError)?.userMessage ?? localized("turn.error.generic")
}
