public import Foundation
internal import IBuddyCore
public import IBuddyServices
public import Observation

/// One model the ChatGPT plan offers, as the picker shows it.
public struct ChatGPTModelChoice: Identifiable, Sendable, Hashable {
    public let id: String
    public let name: String
}

/// Why Settings shows a message under the sign-in button.
public enum ChatGPTNotice: Sendable, Hashable {
    /// The user declined on OpenAI's page.
    case declined
    /// OpenAI couldn't be reached.
    case offline
    /// OpenAI signed the user in but didn't let IBuddy use the plan.
    case planUsageNotGranted
    /// The plan doesn't include what IBuddy needs.
    case notEligible
    /// The session ended without the user signing out.
    case signedOutAfterExpiry
    /// Anything else.
    case failed
}

/// The state of the ChatGPT section of Settings → Providers, and of signing in from a warning in the chat.
///
/// It talks to the account and holds what the screen shows. The secure browser sheet is the view's: the model
/// is given a function that opens it.
@Observable @MainActor
public final class ChatGPTSettingsModel {
    /// Whether the user is signed in.
    public private(set) var session: ChatGPTSessionState = .signedOut(endedBecause: nil)
    /// Whether a sign-in is in progress.
    public private(set) var isSigningIn = false
    /// What went wrong, or `nil`.
    public private(set) var notice: ChatGPTNotice?
    /// The models the plan offers.
    public private(set) var models: [ChatGPTModelChoice] = []
    /// The model chosen, or `nil` while none is.
    public private(set) var chosenModelID: String?
    /// The name of a chosen model that is no longer offered, until the user chooses again.
    public private(set) var removedModelName: String?
    /// Whether the welcome sheet is showing.
    ///
    /// It comes back each time Settings opens until the user taps Continue.
    public var showsWelcome = false
    /// Whether the sign-out confirmation is showing.
    public var confirmsSignOut = false

    private let account: any ChatGPTAccountControlling
    private let openURL: @MainActor (URL) -> Void

    /// Creates the model.
    ///
    /// - Parameters:
    ///   - account: The ChatGPT account.
    ///   - openURL: Opens an address, for Manage usage.
    public init(account: any ChatGPTAccountControlling, openURL: @escaping @MainActor (URL) -> Void) {
        self.account = account
        self.openURL = openURL
    }

    /// Whether a session exists.
    public var isSignedIn: Bool { session.isSignedIn }

    /// The lines under the ChatGPT section, in order.
    ///
    /// While signed in they say what is sent to OpenAI and that ChatGPT can search the web, with OpenAI running
    /// the searches.
    public var footerLines: [String] {
        if isSignedIn {
            [
                String(localized: "chatgpt.footer.signedIn", bundle: .module),
                String(localized: "chatgpt.webSearch", bundle: .module),
            ]
        } else {
            [String(localized: "chatgpt.footer.signedOut", bundle: .module)]
        }
    }

    /// The email of the signed-in account.
    public var email: String? {
        if case .signedIn(let email) = session { email } else { nil }
    }

    // MARK: Loading

    /// Reads where the account stands.
    ///
    /// Signed in, it reads the model list again, and shows the welcome sheet if
    /// the user hasn't tapped Continue on it.
    public func load() async {
        apply(await account.currentState())
        guard session.isSignedIn else { return }
        await account.refreshModels(rejecting: nil)
        await readModels()
        apply(await account.currentState())
        let accepted = await account.welcomeAccepted()
        showsWelcome = session.isSignedIn && !accepted
    }

    /// Follows the account until the task is cancelled, so a session that ends shows at once.
    public func observe() async {
        for await state in await account.stateUpdates() { apply(state) }
    }

    private func apply(_ state: ChatGPTSessionState) {
        session = state
        switch state {
        case .signedIn: notice = nil
        case .signedOut(let reason):
            switch reason {
            case .planNotEligible?: notice = .notEligible
            case .signedOut?: notice = .signedOutAfterExpiry
            default: break
            }
            models = []
            showsWelcome = false
        }
    }

    private func readModels() async {
        models = await account.availableModels().map { ChatGPTModelChoice(id: $0.id, name: $0.displayName) }
        chosenModelID = await account.chosenModelID()
        removedModelName = await account.removedModelName()
    }

    // MARK: Signing in

    /// Signs in, opening OpenAI's page with `present`.
    ///
    /// `present` shows the address in the secure browser sheet and returns when the sheet closes, or when its task
    /// is cancelled. Closing the sheet without finishing is not an error. Returns whether the user is signed in.
    @discardableResult
    public func signIn(using present: @escaping @MainActor @Sendable (URL) async -> Void) async -> Bool {
        guard !isSigningIn else { return false }
        isSigningIn = true
        notice = nil
        defer { isSigningIn = false }
        do {
            let attempt = try await account.beginSignIn()
            guard let callback = await firstCallback(of: attempt, presenting: present) else {
                await account.cancelSignIn()
                return false
            }
            try await account.completeSignIn(callback: callback)
        } catch let error as ChatGPTSignInError {
            notice = Self.notice(for: error)
            return false
        } catch {
            notice = .failed
            return false
        }
        let state = await account.currentState()
        apply(state)
        guard state.isSignedIn else { return false }
        await readModels()
        let accepted = await account.welcomeAccepted()
        showsWelcome = !accepted
        return true
    }

    /// The callback OpenAI sent, or `nil` when the user closed the sheet first.
    private func firstCallback(
        of attempt: SignInAttempt, presenting present: @escaping @MainActor @Sendable (URL) async -> Void
    ) async -> URL? {
        let (results, continuation) = AsyncStream<URL?>.makeStream()
        let sheet = Task {
            await present(attempt.authorizeURL)
            continuation.yield(nil)
        }
        let callback = Task {
            continuation.yield(await attempt.waitForCallback())
        }
        defer {
            // Whichever came second isn't waited for: the sheet closes by itself once the callback is in.
            sheet.cancel()
            callback.cancel()
            continuation.finish()
        }
        var iterator = results.makeAsyncIterator()
        return await iterator.next() ?? nil
    }

    private static func notice(for error: ChatGPTSignInError) -> ChatGPTNotice {
        switch error {
        case .declined: .declined
        case .offline: .offline
        case .planUsageNotGranted: .planUsageNotGranted
        default: .failed
        }
    }

    // MARK: The signed-in account

    /// Chooses the model for the next turns.
    public func chooseModel(_ id: String) async {
        await account.chooseModel(id)
        chosenModelID = id
        removedModelName = nil
    }

    /// The user tapped Continue on the welcome sheet.
    public func continueFromWelcome() async {
        await account.acceptWelcome()
        showsWelcome = false
    }

    /// Opens the page where the user controls how much of their plan IBuddy may use.
    public func manageUsage() async {
        if let url = await account.usageSettingsURL() { openURL(url) }
    }

    /// Signs out, after the confirmation.
    public func signOut() async {
        confirmsSignOut = false
        await account.signOut()
        apply(await account.currentState())
        notice = nil
    }
}
