import IBuddyTestSupport
import SwiftUI
import Testing

@testable import IBuddyDesignSystem

/// The dictation parts of the composer: which controls show, what they say, and how they look.
@Suite("Dictation components")
@MainActor
struct DictationComponentTests {
    private static let english = (name: "English (United Kingdom)", code: "EN")

    private static func dictation(
        _ state: ComposerDictation.State, notice: ComposerDictation.Notice? = nil
    )
        -> ComposerDictation
    {
        ComposerDictation(state: state, notice: notice, languageName: english.name, languageCode: english.code)
    }

    /// The composer on its opaque surface.
    ///
    /// Over glass, dimmed text and the chip's fill are drawn with vibrancy, which a snapshot doesn't capture, so they
    /// would show in the wrong colors. The opaque surface is what Reduce Transparency shows.
    private static func composer(_ dictation: ComposerDictation?, text: String = "") -> some View {
        Composer(text: .constant(text), isStreaming: false, dictation: dictation, onSend: {}, onStop: {})
            .environment(\.ibForceOpaqueSurfaces, true)
    }

    private static func listening(_ words: ComposerDictation.Text, level: Float = 0.6) -> ComposerDictation {
        dictation(.listening(words, level: level))
    }

    private static let sixLines = """
        Remind me to call Ana about the trip on Friday, and to book the table for four at the place near the \
        river. Ask her whether she wants the early train or the late one, and tell her I'll bring the tickets.
        """

    // MARK: The mic

    @Test(.spec("dictation/mic-is-shown-next-to-send"))
    func micIsShownNextToSend() {
        let idle = Self.dictation(.idle)

        #expect(idle.control == .mic)
        #expect(idle.control?.label == "Dictate")
        #expect(!idle.usesTwoRows(isAccessibilitySize: false), "The mic sits on the field's row, just before send")
        #expect(!Composer.canSend(text: "", dictation: idle), "Send is disabled while the composer is empty")
        #expect(Composer.canSend(text: "Remind me", dictation: idle))
        assertSnapshots(
            of: VStack(spacing: Spacing.l) {
                Self.composer(idle)
                Self.composer(idle, text: "Remind me to buy milk")
            }, named: "dictation-idle")
    }

    @Test(.spec("dictation/mic-hidden-on-unsupported-device"))
    func micHiddenOnUnsupportedDevice() {
        let unavailable = Self.dictation(.unavailable)

        #expect(unavailable.control == nil)
        #expect(!unavailable.isOffered, "The composer looks as it does without dictation")
        assertSnapshots(of: Self.composer(unavailable), named: "dictation-unavailable", in: [.light])
    }

    // MARK: Words

    @Test(.spec("dictation/live-text-while-speaking"))
    func liveTextWhileSpeaking() throws {
        let hearing = DictationTranscript.attributed(ComposerDictation.Text(provisional: "call Ana"))
        let settled = DictationTranscript.attributed(ComposerDictation.Text(leading: "Call Ana."))

        let dimmed = try #require(hearing.runs.first)
        #expect(String(hearing[dimmed.range].characters) == "call Ana")
        #expect(dimmed.foregroundColor == .secondary, "Words that may change are dimmed")
        let normal = try #require(settled.runs.first)
        #expect(String(settled[normal.range].characters) == "Call Ana.")
        #expect(normal.foregroundColor == .primary, "Settled words are in the normal style")
        #expect(
            DictationTranscript.accessibilityValue(
                .init(leading: "Call Ana.", provisional: " and tell", trailing: " Hi"))
                == "Call Ana. Hi", "VoiceOver reads the settled words in the draft, not the ones that may change")
        assertSnapshots(
            of: VStack(spacing: Spacing.l) {
                Self.composer(Self.listening(ComposerDictation.Text(provisional: "call Ana")))
                Self.composer(Self.listening(ComposerDictation.Text(leading: "Call Ana.", provisional: " and tell")))
            }, named: "dictation-listening")
    }

    @Test("the draft around the dictated words keeps its normal style")
    func draftAroundTheWordsIsNormal() {
        let text = DictationTranscript.attributed(
            ComposerDictation.Text(leading: "Meet at ", provisional: "three", trailing: " tomorrow"))
        #expect(text.runs.count == 3)
        #expect(text.runs.map(\.foregroundColor) == [.primary, .secondary, .primary])
    }

    @Test("six lines of words, then more than fit")
    func longTranscripts() {
        assertSnapshots(
            of: VStack(spacing: Spacing.l) {
                Self.composer(Self.listening(ComposerDictation.Text(leading: Self.sixLines)))
                Self.composer(
                    Self.listening(
                        ComposerDictation.Text(leading: Self.sixLines + " " + Self.sixLines, provisional: " and")))
            }, named: "dictation-long", in: [.light, .dark])
    }

    @Test(.spec("dictation/nothing-heard-yet"))
    func nothingHeardYet() {
        #expect(ComposerDictation.Text().isEmpty)
        #expect(DSString.resolve("composer.listening") == "Listening…")
        assertSnapshots(
            of: Self.composer(Self.listening(ComposerDictation.Text(), level: 0)), named: "dictation-nothing-heard")
    }

    // MARK: The level meter

    @Test(.spec("dictation/level-meter-follows-the-voice"))
    func levelMeterFollowsTheVoice() {
        let silent = DictationLevelMeter.barHeights(level: 0)
        let quiet = DictationLevelMeter.barHeights(level: 0.2)
        let loud = DictationLevelMeter.barHeights(level: 0.8)

        #expect(Set(silent).count == 1, "Silence is a flat line")
        #expect(zip(quiet, loud).allSatisfy { $0 < $1 }, "Every bar rises with the voice")
        #expect(zip(silent, quiet).allSatisfy { $0 < $1 })
        #expect(DictationLevelMeter.barHeights(level: 3) == DictationLevelMeter.barHeights(level: 1))
        #expect(DictationLevelMeter.Style.resolve(reduceMotion: false) == .bars)
    }

    @Test(.spec("dictation/reduce-motion-makes-the-meter-still"))
    func reduceMotionMakesTheMeterStill() {
        #expect(DictationLevelMeter.Style.resolve(reduceMotion: true) == .still)

        var change = Transaction(animation: .default)
        DictationTranscript.replaceWithoutAnimation(&change)
        #expect(change.animation == nil, "Dimmed words turn normal without animation")
        assertSnapshots(
            of: Self.composer(Self.listening(ComposerDictation.Text(leading: "Call Ana", provisional: " and tell")))
                .environment(\._accessibilityReduceMotion, true),
            named: "dictation-reduce-motion", in: [.light, .dark])
    }

    // MARK: Accessibility

    @Test(.spec("dictation/controls-are-labelled"))
    func controlsAreLabelled() {
        #expect(Self.dictation(.idle).control?.label == "Dictate")
        #expect(Self.dictation(.listening(.init(), level: 0)).control?.label == "Stop Dictation")
        #expect(Self.dictation(.preparing(progress: 0.4)).control?.label == "Cancel Download")
        #expect(
            LanguageChip.accessibilityLabel(name: Self.english.name) == "Dictation language, English (United Kingdom)")

        let mic = ComposerDictation.Control.mic
        #expect(mic.hint?.isEmpty == false, "The mic says what it does")
        #expect(mic.inputLabels.contains("Dictate"), "Voice Control answers to the label")
        #expect(mic.inputLabels.count > 1, "and to a spoken alternative")
        for control in [ComposerDictation.Control.done, .cancelDownload] {
            #expect(control.inputLabels == [control.label])
        }
        #expect(Set([mic, .done, .cancelDownload].map(\.identifier)).count == 3)
    }

    @Test(.spec("dictation/largest-text-size-and-reduce-motion"))
    func largestTextSizeAndReduceMotion() {
        #expect(Self.dictation(.idle).usesTwoRows(isAccessibilitySize: true), "Two rows at accessibility sizes")
        #expect(Self.listening(ComposerDictation.Text(leading: "Hi")).usesTwoRows(isAccessibilitySize: false))
        #expect(Self.dictation(.preparing(progress: nil)).usesTwoRows(isAccessibilitySize: false))
        #if os(iOS)
            assertSnapshots(
                of: VStack(spacing: Spacing.l) {
                    Self.composer(Self.listening(ComposerDictation.Text(leading: "Call Ana", provisional: " and tell")))
                    Self.composer(Self.dictation(.idle))
                }
                .environment(\._accessibilityReduceMotion, true),
                named: "dictation-largest", in: [.lightLargest, .darkLargest])
        #endif
    }

    // MARK: The language and the notices

    @Test("the language chip, with its name and with its code when space is short")
    func languageChip() {
        assertSnapshots(
            of: VStack(alignment: .leading, spacing: Spacing.m) {
                LanguageChip(name: "Portuguese (Brazil)", code: "PT")
                LanguageChip(name: "Portuguese (Brazil)", code: "PT").frame(width: 90)
            }, named: "language-chip")
    }

    @Test("each notice")
    func notices() {
        let notices: [ComposerDictation.Notice] = [
            .microphoneDenied, .speechDenied, .offline, .downloadFailed, .stopped, .failed,
        ]
        assertSnapshots(
            of: VStack(spacing: Spacing.s) {
                ForEach(notices, id: \.self) { notice in
                    ComposerNotice(notice, onAction: {}, onDismiss: {})
                }
            }, named: "notices")
    }

    @Test("the download progress with its cancel control")
    func downloading() {
        assertSnapshots(of: Self.composer(Self.dictation(.preparing(progress: 0.4))), named: "dictation-downloading")
    }
}
