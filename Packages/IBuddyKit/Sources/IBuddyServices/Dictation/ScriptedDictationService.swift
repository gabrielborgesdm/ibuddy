#if DEBUG
    public import IBuddyCore
    public import IBuddyPluginSDK
    internal import Synchronization

    /// Dictation that plays fixed words instead of listening, for UI tests.
    ///
    /// Debug builds only.
    ///
    /// Each session hears the next phrase of the script: first its words in lower case as provisional text, then the
    /// phrase itself as settled text. The session stays open until it is finished or cancelled, like a person who
    /// stopped talking. It never touches the microphone.
    public final class ScriptedDictationService: DictationService, Sendable {
        private struct State {
            var next = 0
            var session: AsyncThrowingStream<DictationEvent, any Error>.Continuation?
            var playing: Task<Void, Never>?
        }

        private let phrases: [String]
        private let state = Mutex(State())

        /// Creates the service.
        ///
        /// Sessions take `phrases` in turn, and repeat the last one when they run out.
        public init(phrases: [String] = ["Call Ana.", "And tell her I'm late."]) {
            self.phrases = phrases
        }

        public var isAvailable: Bool { get async { true } }

        public func supportedLanguages() async -> [DictationLanguage] {
            ["en-US", "en-GB", "pt-BR", "es-MX", "fr-FR", "ja-JP"].map { DictationLanguage(identifier: $0) }
        }

        public func installState(of _: DictationLanguage) async -> DictationInstallState { .installed }

        public func prepare(_: DictationLanguage) -> AsyncThrowingStream<Double, any Error> {
            AsyncThrowingStream { $0.finish() }
        }

        public func start(language _: DictationLanguage) -> AsyncThrowingStream<DictationEvent, any Error> {
            let (stream, continuation) = AsyncThrowingStream<DictationEvent, any Error>.makeStream()
            let phrase = state.withLock { state -> String in
                defer { state.next += 1 }
                return phrases.isEmpty ? "" : phrases[min(state.next, phrases.count - 1)]
            }
            let playing = Task {
                try? await Task.sleep(for: .milliseconds(400))
                continuation.yield(.level(0.6))
                continuation.yield(.provisional(phrase.lowercased().trimmingCharacters(in: .punctuationCharacters)))
                try? await Task.sleep(for: .milliseconds(400))
                continuation.yield(.settled(phrase))
                continuation.yield(.level(0.1))
            }
            state.withLock { state in
                state.playing?.cancel()
                state.session = continuation
                state.playing = playing
            }
            return stream
        }

        public func finish() async {
            let (session, playing) = state.withLock { state in
                defer {
                    state.session = nil
                    state.playing = nil
                }
                return (state.session, state.playing)
            }
            await playing?.value
            session?.yield(.ended)
            session?.finish()
        }

        public func cancel() async {
            let (session, playing) = state.withLock { state in
                defer {
                    state.session = nil
                    state.playing = nil
                }
                return (state.session, state.playing)
            }
            playing?.cancel()
            session?.finish()
        }
    }

    /// Grants every permission without asking, so UI tests never meet a system prompt.
    ///
    /// Debug builds only.
    public struct GrantingPermissions: PermissionsBroker {
        /// Creates the broker.
        public init() {}
        public func status(of _: SystemPermission) async -> PermissionStatus { .granted }
        public func request(_: SystemPermission) async -> PermissionResult { .granted }
    }
#endif
