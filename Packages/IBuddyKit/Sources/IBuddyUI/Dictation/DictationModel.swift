public import Foundation
internal import IBuddyCore
internal import IBuddyDesignSystem
public import IBuddyPluginSDK
public import Observation

/// Says things aloud to VoiceOver, and tells when it has finished.
public protocol DictationAnnouncer: Sendable {
    /// Whether VoiceOver is running.
    @MainActor var isVoiceOverRunning: Bool { get }
    /// Announces `text` and returns when VoiceOver has finished saying it.
    @MainActor func announce(_ text: String) async
}

/// The announcer for a screen reader that isn't running: it says nothing.
public struct SilentDictationAnnouncer: DictationAnnouncer {
    /// Creates the announcer.
    public init() {}
    @MainActor public var isVoiceOverRunning: Bool { false }
    @MainActor public func announce(_: String) async {}
}

/// Dictation in the chat composer: when it listens, what it has heard, and what happens to the text.
///
/// Text is either live or editable, never both. While listening, the draft is not touched. Every way listening
/// can end goes through one commit step, which writes what was heard into the draft at the insertion point, so
/// nothing that was transcribed is lost.
@Observable @MainActor
public final class DictationModel {

    /// What dictation is doing.
    public internal(set) var phase: Phase = .unavailable
    /// What to tell the person, or `nil`.
    public internal(set) var notice: Notice?
    /// The language dictation uses now, or `nil` before it is known.
    public internal(set) var currentLanguage: DictationLanguage?
    /// The languages used recently, the current one first.
    public internal(set) var recentLanguages: [DictationLanguage] = []
    /// Every language the device supports, sorted by name.
    public internal(set) var supportedLanguages: [DictationLanguage] = []
    /// Which languages need a download.
    public internal(set) var notInstalled: Set<String> = []
    /// How far the download is, from 0 to 1, or `nil` before it is known.
    public internal(set) var downloadProgress: Double?
    /// The loudness of the microphone, from 0 to 1.
    public internal(set) var level: Float = 0
    /// Whether the language list is on screen.
    public var isPickerPresented = false
    /// A request to move the cursor, for the composer.
    public internal(set) var cursorRequest: CursorRequest?

    // What was heard in this session, apart from the draft.
    var committed = ""
    var tail = ""
    /// Where the words go, as character offsets in the draft, which doesn't change while listening.
    var insertion: Range<Int> = 0..<0
    /// The selection the composer last reported.
    var selection: Range<Int>?

    let chat: ChatModel
    let service: any DictationService
    let permissions: any PermissionsBroker
    let memory: any DictationLanguageMemory
    let clock: any Clock<Duration>
    let announcer: any DictationAnnouncer
    let keyboardLanguage: @MainActor () -> String?
    let preferredLanguages: [String]
    let openSettings: @MainActor () -> Void

    var sessionID = 0
    var cursorToken = 0
    var eventsTask: Task<Void, Never>?
    var startTask: Task<Void, Never>?
    var downloadTask: Task<Void, Never>?
    var silenceTask: Task<Void, Never>?
    var commitTask: Task<Void, Never>?
    var isRequesting = false
    /// Goes up each time dictation is stopped, so a start that was waiting for an answer gives up.
    var generation = 0
    /// The language whose download failed, which Try Again downloads again.
    var failedDownload: DictationLanguage?
    /// Whether the session is still sending events.
    var eventsRunning = false

    /// How long without speech ends listening.
    static let silenceTimeout: Duration = .seconds(60)
    /// How long to wait for the recognizer's last words once listening is told to stop.
    static let finishWait: Duration = .seconds(1)

    /// Creates the model.
    ///
    /// - Parameters:
    ///   - chat: The conversation whose draft the words go into.
    ///   - service: What turns speech into text.
    ///   - permissions: Asks for microphone and speech access.
    ///   - memory: Remembers the languages used.
    ///   - clock: Times the silence and the wait for the last words.
    ///   - announcer: Speaks to VoiceOver.
    ///   - keyboardLanguage: The active keyboard's language, as a BCP-47 identifier.
    ///   - preferredLanguages: The person's preferred languages, in order.
    ///   - openSettings: Opens the app's page in Settings.
    public init(
        chat: ChatModel, service: any DictationService, permissions: any PermissionsBroker,
        memory: any DictationLanguageMemory, clock: any Clock<Duration> = ContinuousClock(),
        announcer: any DictationAnnouncer = SilentDictationAnnouncer(),
        keyboardLanguage: @escaping @MainActor () -> String? = { nil },
        preferredLanguages: [String] = Locale.preferredLanguages, openSettings: @escaping @MainActor () -> Void = {}
    ) {
        self.chat = chat
        self.service = service
        self.permissions = permissions
        self.memory = memory
        self.clock = clock
        self.announcer = announcer
        self.keyboardLanguage = keyboardLanguage
        self.preferredLanguages = preferredLanguages
        self.openSettings = openSettings
    }

    #if DEBUG
        /// Shows `notice`, for previews.
        func showNoticeForPreview(_ notice: Notice) { self.notice = notice }
    #endif

    // MARK: Actions from the composer

    /// The mic was tapped.
    public func micTapped() {
        guard phase == .idle, !isRequesting else { return }
        notice = nil
        Task { await begin(language: nil) }
    }

    /// The composer reports where the selection is.
    public func selectionChanged(_ range: Range<Int>?) {
        guard phase == .idle || phase == .unavailable else { return }
        selection = range
    }

    /// Done was tapped: stops listening and keeps the words as text.
    public func done() {
        Task { await commit(.done) }
    }

    /// The transcript was tapped: stops listening and lets the person edit.
    public func tapTranscript() {
        Task { await commit(.tapTranscript) }
    }

    /// Send was tapped.
    ///
    /// Sends everything that was said as one message.
    public func send() {
        guard phase == .listening || phase == .finishing else {
            chat.send()
            return
        }
        Task {
            await commit(.send)
            chat.send()
        }
    }

    /// The app went to the background.
    ///
    /// Capture stops and what was heard is kept.
    public func didEnterBackground() {
        guard phase == .listening else { return }
        Task { await commit(.background) }
    }

    /// The chat is going away: stops anything dictation is doing.
    ///
    /// Words heard so far are kept in the draft, as when the app goes to the background. A download stops, and a
    /// start that is still waiting for permission or a language never begins listening.
    public func stop() async {
        generation += 1
        downloadTask?.cancel()
        downloadTask = nil
        downloadProgress = nil
        isPickerPresented = false
        switch phase {
        case .preparing: phase = .idle
        case .listening: await commit(.background)
        case .finishing: if let commitTask { await commitTask.value }
        case .idle, .unavailable: break
        }
    }

    /// Picks a language.
    ///
    /// While listening, what was heard so far is kept and listening goes on in the new language.
    public func select(_ language: DictationLanguage) {
        isPickerPresented = false
        switch phase {
        case .unavailable, .finishing: return
        case .idle:
            guard !isRequesting else { return }
            notice = nil
            Task { await begin(language: language) }
        case .preparing:
            downloadTask?.cancel()
            downloadTask = nil
            phase = .idle
            Task { await begin(language: language) }
        case .listening:
            let generation = generation
            Task {
                await commit(.languageChange)
                await begin(language: language, afterCommit: true, generation: generation)
            }
        }
    }

    /// Opens the full language list, from the language chip or "More Languages…" in the quick menu.
    public func showAllLanguages() {
        isPickerPresented = true
    }

    /// The cancel control was tapped while a language downloads.
    public func cancelDownload() {
        guard phase == .preparing else { return }
        downloadTask?.cancel()
        downloadTask = nil
        downloadProgress = nil
        phase = .idle
    }

    /// The button in the notice was tapped.
    public func noticeAction() {
        switch notice {
        case .microphoneDenied, .speechDenied: openSettings()
        case .downloadFailed:
            guard phase == .idle, !isRequesting, let language = failedDownload else { return }
            notice = nil
            Task { await begin(language: language) }
        default: break
        }
    }

    /// The notice was dismissed.
    public func dismissNotice() { notice = nil }
}
