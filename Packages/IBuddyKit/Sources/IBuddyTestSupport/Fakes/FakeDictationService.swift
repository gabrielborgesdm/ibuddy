public import IBuddyCore
internal import Synchronization

/// A dictation service that does what a test or a preview tells it to.
///
/// It never touches a microphone. A test pushes what the recognizer "hears" with ``emit(_:)``, or lets
/// ``finish()`` deliver a script, and reads back which calls were made.
public final class FakeDictationService: DictationService, Sendable {
    /// What happens when a language is prepared.
    public enum Download: Sendable, Hashable {
        /// Reports each step in order, then the language is installed.
        case succeeds(steps: [Double])
        /// Fails with the error after the first steps.
        case fails(DictationError, after: [Double])
        /// Stays open until ``completeDownload()``, ``failDownload(_:)`` or cancellation.
        case waits
    }

    /// A call the model made.
    public enum Call: Sendable, Hashable {
        case start(language: String)
        case finish
        case cancel
        case prepare(language: String)
        case cancelledPreparation(language: String)
    }

    private struct State {
        var available: Bool
        var languages: [DictationLanguage]
        var installStates: [String: DictationInstallState]
        var download: Download
        var offline: Bool
        var finishDelivers: [DictationEvent]?
        var startFailure: DictationError?
        var session: AsyncThrowingStream<DictationEvent, any Error>.Continuation?
        var preparation: AsyncThrowingStream<Double, any Error>.Continuation?
        var calls: [Call] = []
    }

    private let state: Mutex<State>

    /// Creates a fake.
    ///
    /// - Parameters:
    ///   - isAvailable: Whether the device can transcribe on-device.
    ///   - languages: What ``supportedLanguages()`` returns.
    ///   - installStates: The state of each language by id. A supported language not listed is installed.
    ///   - download: What ``prepare(_:)`` does.
    ///   - isOffline: Whether preparing a language that isn't installed fails with ``DictationError/offline``.
    ///   - finishDelivers: What ``finish()`` sends before it ends the session. `nil` sends nothing and leaves the
    ///     session open, like a recognizer that never answers.
    public init(
        isAvailable: Bool = true,
        languages: [DictationLanguage] = FakeDictationService.sampleLanguages,
        installStates: [String: DictationInstallState] = [:],
        download: Download = .succeeds(steps: [0.5, 1]),
        isOffline: Bool = false,
        finishDelivers: [DictationEvent]? = []
    ) {
        state = Mutex(
            State(
                available: isAvailable, languages: languages, installStates: installStates, download: download,
                offline: isOffline, finishDelivers: finishDelivers))
    }

    /// A few languages for tests and previews.
    public static let sampleLanguages: [DictationLanguage] = [
        "en-US", "en-GB", "pt-BR", "pt-PT", "es-MX", "es-ES", "fr-FR", "de-DE", "ja-JP", "ar-SA",
    ].map { DictationLanguage(identifier: $0) }

    // MARK: Test controls

    /// Whether the device can transcribe.
    public var isAvailableValue: Bool {
        get { state.withLock { $0.available } }
        set { state.withLock { $0.available = newValue } }
    }

    /// Whether the device is offline.
    public var isOffline: Bool {
        get { state.withLock { $0.offline } }
        set { state.withLock { $0.offline = newValue } }
    }

    /// Changes the state of a language.
    public func setInstallState(_ installState: DictationInstallState, for language: DictationLanguage) {
        state.withLock { $0.installStates[language.id] = installState }
    }

    /// Replaces the languages the device supports.
    public func setLanguages(_ languages: [DictationLanguage]) {
        state.withLock { $0.languages = languages }
    }

    /// Makes the next ``start(language:)`` throw `error` at once.
    public func failNextStart(with error: DictationError?) {
        state.withLock { $0.startFailure = error }
    }

    /// Sends an event to the running session, as if the recognizer produced it.
    public func emit(_ event: DictationEvent) {
        let session = state.withLock { $0.session }
        session?.yield(event)
    }

    /// Ends the running session by throwing `error`, as a recognizer failure does.
    public func fail(with error: DictationError) {
        let session = state.withLock { state -> AsyncThrowingStream<DictationEvent, any Error>.Continuation? in
            defer { state.session = nil }
            return state.session
        }
        session?.finish(throwing: error)
    }

    /// Ends the running session normally, after `ended`.
    public func endSession() {
        let session = state.withLock { state -> AsyncThrowingStream<DictationEvent, any Error>.Continuation? in
            defer { state.session = nil }
            return state.session
        }
        session?.yield(.ended)
        session?.finish()
    }

    /// Finishes a download that is waiting, and installs the language.
    public func completeDownload(of language: DictationLanguage) {
        let preparation = state.withLock { state -> AsyncThrowingStream<Double, any Error>.Continuation? in
            state.installStates[language.id] = .installed
            defer { state.preparation = nil }
            return state.preparation
        }
        preparation?.yield(1)
        preparation?.finish()
    }

    /// Reports progress on a download that is waiting.
    public func reportProgress(_ progress: Double) {
        let preparation = state.withLock { $0.preparation }
        preparation?.yield(progress)
    }

    /// Fails a download that is waiting.
    public func failDownload(_ error: DictationError = .assetDownloadFailed) {
        let preparation = state.withLock { state -> AsyncThrowingStream<Double, any Error>.Continuation? in
            defer { state.preparation = nil }
            return state.preparation
        }
        preparation?.finish(throwing: error)
    }

    /// Every call made so far, in order.
    public var calls: [Call] { state.withLock { $0.calls } }

    /// Whether a session is running.
    public var isListening: Bool { state.withLock { $0.session != nil } }

    // MARK: DictationService

    public var isAvailable: Bool { get async { state.withLock { $0.available } } }

    public func supportedLanguages() async -> [DictationLanguage] { state.withLock { $0.languages } }

    public func installState(of language: DictationLanguage) async -> DictationInstallState {
        state.withLock { state in
            guard state.languages.contains(language) else { return .unsupported }
            return state.installStates[language.id] ?? .installed
        }
    }

    public func prepare(_ language: DictationLanguage) -> AsyncThrowingStream<Double, any Error> {
        let (stream, continuation) = AsyncThrowingStream<Double, any Error>.makeStream()
        let plan = state.withLock { state -> (Download, Bool) in
            state.calls.append(.prepare(language: language.id))
            return (state.download, state.offline)
        }
        continuation.onTermination = { [weak self] reason in
            guard let self, case .cancelled = reason else { return }
            self.state.withLock {
                $0.calls.append(.cancelledPreparation(language: language.id))
                $0.preparation = nil
            }
        }
        if plan.1 {
            continuation.finish(throwing: DictationError.offline)
            return stream
        }
        switch plan.0 {
        case .succeeds(let steps):
            for step in steps { continuation.yield(step) }
            state.withLock { $0.installStates[language.id] = .installed }
            continuation.finish()
        case .fails(let error, let steps):
            for step in steps { continuation.yield(step) }
            continuation.finish(throwing: error)
        case .waits:
            state.withLock { $0.preparation = continuation }
        }
        return stream
    }

    public func start(language: DictationLanguage) -> AsyncThrowingStream<DictationEvent, any Error> {
        let (stream, continuation) = AsyncThrowingStream<DictationEvent, any Error>.makeStream()
        let failure = state.withLock { state -> DictationError? in
            state.calls.append(.start(language: language.id))
            defer { state.startFailure = nil }
            if state.startFailure == nil { state.session = continuation }
            return state.startFailure
        }
        if let failure { continuation.finish(throwing: failure) }
        return stream
    }

    public func finish() async {
        typealias Session = AsyncThrowingStream<DictationEvent, any Error>.Continuation
        let (session, delivers) = state.withLock { state -> (Session?, [DictationEvent]?) in
            state.calls.append(.finish)
            guard let delivers = state.finishDelivers else { return (state.session, nil) }
            defer { state.session = nil }
            return (state.session, delivers)
        }
        guard let delivers else { return }
        for event in delivers { session?.yield(event) }
        session?.yield(.ended)
        session?.finish()
    }

    public func cancel() async {
        let session = state.withLock { state -> AsyncThrowingStream<DictationEvent, any Error>.Continuation? in
            state.calls.append(.cancel)
            defer { state.session = nil }
            return state.session
        }
        session?.finish()
    }
}
