public import SwiftUI

/// What the composer is showing while the person dictates: the words, the language and what the controls do.
///
/// It holds plain values and closures, so the design system doesn't import any speech framework. Pass `nil` to
/// ``Composer`` to get the composer without a mic.
public struct ComposerDictation {
    /// The words on screen, split by how settled they are.
    public struct Text: Equatable, Sendable {
        /// The draft before the dictated words, and the words that are settled.
        public var leading: String
        /// The words that may still be corrected.
        public var provisional: String
        /// The draft after the dictated words.
        public var trailing: String

        /// Creates the text.
        public init(leading: String = "", provisional: String = "", trailing: String = "") {
            self.leading = leading
            self.provisional = provisional
            self.trailing = trailing
        }

        /// Whether nothing has been heard and the draft is empty.
        public var isEmpty: Bool { leading.isEmpty && provisional.isEmpty && trailing.isEmpty }
    }

    /// What the composer is doing.
    public enum State: Equatable, Sendable {
        /// The device can't dictate, so there is no mic.
        case unavailable
        /// The mic is shown and nothing is happening.
        case idle
        /// A language is downloading. `progress` runs from 0 to 1, or is `nil` before it is known.
        case preparing(progress: Double?)
        /// Listening. `level` is the loudness from 0 to 1.
        case listening(Text, level: Float)
    }

    /// Something to tell the person.
    public enum Notice: Equatable, Sendable {
        case microphoneDenied, speechDenied, offline, downloadFailed, stopped, failed
    }

    /// Where the cursor goes, and whether the field takes focus.
    ///
    /// A new `token` is a new request, even for the same offset.
    public struct Cursor: Equatable, Sendable {
        /// The position, as a number of characters from the start of the draft.
        public var offset: Int
        /// Whether the field is focused so the keyboard comes up.
        public var focus: Bool
        /// Tells one request from the next.
        public var token: Int

        /// Creates a request.
        public init(offset: Int, focus: Bool, token: Int) {
            self.offset = offset
            self.focus = focus
            self.token = token
        }
    }

    /// What the composer is doing.
    public var state: State
    /// A notice above the field, or `nil`.
    public var notice: Notice?
    /// The language's name in the app's language, for example "Portuguese (Brazil)".
    public var languageName: String
    /// A short code for tight spaces, for example `PT`.
    public var languageCode: String
    /// A request to move the cursor.
    public var cursor: Cursor?
    /// The menu shown on a long-press of the mic, or `nil` for none.
    public var quickMenu: AnyView?
    /// The mic was tapped.
    public var onMic: () -> Void
    /// The done control was tapped.
    public var onDone: () -> Void
    /// The language button was tapped.
    public var onLanguage: () -> Void
    /// The transcript was tapped, which ends listening so the text can be edited.
    public var onTapTranscript: () -> Void
    /// The cancel control was tapped while a language downloads.
    public var onCancelDownload: () -> Void
    /// The button in the notice was tapped.
    public var onNoticeAction: () -> Void
    /// The notice was dismissed.
    public var onNoticeDismiss: () -> Void
    /// The selection in the field changed, as character offsets, or `nil` when there is none.
    public var onSelectionChange: (Range<Int>?) -> Void

    /// Creates the value.
    public init(
        state: State, notice: Notice? = nil, languageName: String, languageCode: String, cursor: Cursor? = nil,
        quickMenu: AnyView? = nil, onMic: @escaping () -> Void = {}, onDone: @escaping () -> Void = {},
        onLanguage: @escaping () -> Void = {}, onTapTranscript: @escaping () -> Void = {},
        onCancelDownload: @escaping () -> Void = {}, onNoticeAction: @escaping () -> Void = {},
        onNoticeDismiss: @escaping () -> Void = {}, onSelectionChange: @escaping (Range<Int>?) -> Void = { _ in }
    ) {
        self.state = state
        self.notice = notice
        self.languageName = languageName
        self.languageCode = languageCode
        self.cursor = cursor
        self.quickMenu = quickMenu
        self.onMic = onMic
        self.onDone = onDone
        self.onLanguage = onLanguage
        self.onTapTranscript = onTapTranscript
        self.onCancelDownload = onCancelDownload
        self.onNoticeAction = onNoticeAction
        self.onNoticeDismiss = onNoticeDismiss
        self.onSelectionChange = onSelectionChange
    }

    /// Whether the mic is offered.
    var isOffered: Bool { state != .unavailable }

    /// Whether the composer is listening.
    var isListening: Bool {
        if case .listening = state { return true }
        return false
    }

    /// Whether the composer is waiting for a download.
    var isPreparing: Bool {
        if case .preparing = state { return true }
        return false
    }

    /// The control just before send, or `nil` when the device can't dictate.
    var control: Control? {
        switch state {
        case .unavailable: nil
        case .idle: .mic
        case .listening: .done
        case .preparing: .cancelDownload
        }
    }

    /// Whether the words or the field go on one row and the controls on a second one.
    func usesTwoRows(isAccessibilitySize: Bool) -> Bool {
        isListening || isPreparing || isAccessibilitySize
    }

    /// The round control beside send.
    enum Control: Equatable, Sendable {
        /// Starts dictation.
        case mic
        /// Stops listening and keeps the words.
        case done
        /// Stops waiting for a language to download.
        case cancelDownload

        var symbol: String {
            switch self {
            case .mic: "mic.fill"
            case .done: "checkmark"
            case .cancelDownload: "xmark"
            }
        }

        /// What VoiceOver reads.
        var label: String {
            switch self {
            case .mic: DSString.resolve("composer.dictate")
            case .done: DSString.resolve("composer.dictate.done")
            case .cancelDownload: DSString.resolve("composer.dictate.cancel")
            }
        }

        /// What VoiceOver adds after a pause, or `nil`.
        var hint: String? {
            self == .mic ? DSString.resolve("composer.dictate.hint") : nil
        }

        /// The names Voice Control answers to.
        var inputLabels: [String] {
            self == .mic ? [label, DSString.resolve("composer.dictate.voiceControl")] : [label]
        }

        var identifier: String {
            switch self {
            case .mic: "composer.mic"
            case .done: "composer.done"
            case .cancelDownload: "composer.cancelDownload"
            }
        }
    }
}
