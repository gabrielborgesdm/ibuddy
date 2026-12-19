#if DEBUG
    public import Foundation
    public import IBuddyCore
    public import IBuddyServices

    /// A ChatGPT account that plays a script, for previews and tests of the screen models.
    public actor PreviewChatGPTAccount: ChatGPTAccountControlling {
        /// What finishing a sign-in does.
        public enum Outcome: Sendable {
            /// Signs in as this email.
            case signsIn(email: String)
            /// Fails with this error.
            case fails(ChatGPTSignInError)
        }

        /// Where the account stands.
        ///
        /// Set it to start somewhere.
        public var state: ChatGPTSessionState
        /// The models the plan offers.
        public var models: [RemoteModel]
        /// The model chosen.
        public var chosen: String?
        /// A chosen model that is gone.
        public var removed: String?
        /// Models OpenAI refused during a turn: they stay in the list and are no longer offered, as with the real
        /// account.
        public private(set) var rejected: Set<String> = []
        /// Whether Continue was tapped on the welcome sheet.
        public var welcome: Bool
        /// What finishing a sign-in does.
        public var outcome: Outcome
        /// The address the callback arrives at, or `nil` for a sheet that is closed without one.
        public var callback: URL?
        /// What `beginSignIn` throws instead of starting, if set.
        public var beginError: ChatGPTSignInError?
        /// What the next model list read does to `state`, for a plan that is no longer eligible.
        public var endsSessionOnRefresh: UnavailableReason?

        public private(set) var signInCount = 0
        public private(set) var cancelCount = 0
        public private(set) var signOutCount = 0
        public private(set) var refreshes: [String?] = []
        public private(set) var usageURL = URL(string: "https://chatgpt.com/settings/usage")

        private var observers: [UUID: AsyncStream<ChatGPTSessionState>.Continuation] = [:]
        private var pending: AsyncStream<URL?>.Continuation?

        /// The models an account offers unless told otherwise.
        public static let defaultModels = [
            RemoteModel(id: "gpt-6-luna", displayName: "GPT-6 Luna", contextWindow: 272_000),
            RemoteModel(id: "gpt-5.6-luna", displayName: "GPT-5.6 Luna", contextWindow: 272_000),
        ]

        /// Creates an account.
        public init(
            state: ChatGPTSessionState = .signedOut(endedBecause: nil),
            models: [RemoteModel] = PreviewChatGPTAccount.defaultModels, chosen: String? = nil, welcome: Bool = false,
            outcome: Outcome = .signsIn(email: "person@example.com"),
            callback: URL? = URL(string: "http://127.0.0.1:1/auth/callback?code=x&state=y")
        ) {
            self.state = state
            self.models = models
            self.chosen = chosen
            self.welcome = welcome
            self.outcome = outcome
            self.callback = callback
        }

        public func set(
            state: ChatGPTSessionState? = nil, endsSessionOnRefresh: UnavailableReason? = nil,
            models: [RemoteModel]? = nil,
            removed: String? = nil
        ) {
            if let state {
                self.state = state
                publish()
            }
            if let endsSessionOnRefresh { self.endsSessionOnRefresh = endsSessionOnRefresh }
            if let models { self.models = models }
            if let removed { self.removed = removed }
        }

        public func setBeginError(_ error: ChatGPTSignInError?) { beginError = error }

        public func currentState() -> ChatGPTSessionState { state }

        public func stateUpdates() -> AsyncStream<ChatGPTSessionState> {
            let id = UUID()
            let (stream, continuation) = AsyncStream<ChatGPTSessionState>.makeStream(
                bufferingPolicy: .bufferingNewest(1))
            observers[id] = continuation
            continuation.yield(state)
            return stream
        }

        public func beginSignIn() throws -> SignInAttempt {
            signInCount += 1
            if let beginError { throw beginError }
            let (stream, continuation) = AsyncStream<URL?>.makeStream()
            pending = continuation
            let callback = callback
            if let callback { continuation.yield(callback) }
            return SignInAttempt(
                authorizeURL: URL(string: "https://auth.openai.com/oauth/authorize")!,
                waitForCallback: {
                    var iterator = stream.makeAsyncIterator()
                    return await iterator.next() ?? nil
                })
        }

        public func completeSignIn(callback _: URL) throws {
            pending?.finish()
            pending = nil
            switch outcome {
            case .fails(let error): throw error
            case .signsIn(let email):
                state = .signedIn(email: email)
                if let reason = endsSessionOnRefresh {
                    state = .signedOut(endedBecause: reason)
                }
                publish()
            }
        }

        public func cancelSignIn() {
            cancelCount += 1
            pending?.yield(nil)
            pending?.finish()
            pending = nil
        }

        public func signOut() {
            signOutCount += 1
            state = .signedOut(endedBecause: nil)
            publish()
        }

        public func refreshModels(rejecting rejected: String?) {
            refreshes.append(rejected)
            if let rejected { self.rejected.insert(rejected) }
            if let rejected, chosen == rejected {
                removed = models.first { $0.id == rejected }?.displayName ?? rejected
                chosen = models.first { $0.id != rejected }?.id
            }
            if let chosen, !models.contains(where: { $0.id == chosen }) {
                removed = chosen
                self.chosen = models.first?.id
            } else if chosen == nil, state.isSignedIn {
                chosen = models.first?.id
            }
        }

        public func availableModels() -> [RemoteModel] { models }
        public func chosenModelID() -> String? { chosen }
        public func isModelOffered(_ slug: String) -> Bool {
            !rejected.contains(slug) && models.contains { $0.id == slug }
        }
        public func removedModelName() -> String? { removed }

        public func chooseModel(_ id: String) {
            chosen = id
            removed = nil
        }

        public func welcomeAccepted() -> Bool { welcome }
        public func acceptWelcome() { welcome = true }
        public func usageSettingsURL() -> URL? { usageURL }

        private func publish() {
            for continuation in observers.values { continuation.yield(state) }
        }
    }
#endif
