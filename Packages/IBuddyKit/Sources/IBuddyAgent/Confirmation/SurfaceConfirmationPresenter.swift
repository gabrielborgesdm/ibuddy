public import IBuddyCore
internal import Synchronization

/// The confirmation presenter a turn holds.
///
/// It forwards to whichever surface owns the turn right now. A turn that starts in an intent and moves into the app keeps one presenter. Only the surface behind it changes.
public final class SurfaceConfirmationPresenter: ConfirmationPresenter {
    private let current: Mutex<any ConfirmationPresenter>

    /// Creates a presenter that starts with `presenter`.
    public init(_ presenter: any ConfirmationPresenter) {
        current = Mutex(presenter)
    }

    /// Sends later confirmations to `presenter`, for example when an intent turn moves into the app.
    public func switchTo(_ presenter: any ConfirmationPresenter) {
        current.withLock { $0 = presenter }
    }

    public func confirm(_ request: ConfirmationRequest) async -> ConfirmationAnswer {
        let presenter = current.withLock { $0 }
        return await presenter.confirm(request)
    }
}
