import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyUI

// MARK: - Live text and the ways listening ends

@Suite("Dictation: words and stopping")
@MainActor
struct DictationListeningTests {
    @Test(.spec("dictation/live-text-while-speaking"))
    func liveTextWhileSpeaking() async {
        let rig = DictationRig()
        await rig.startListening()

        rig.service.emit(.provisional("call Ana"))
        #expect(await eventually { rig.model.transcript.provisional == "call Ana" })
        #expect(rig.model.transcript.leading.isEmpty, "Words that may change are not shown as settled")

        rig.service.emit(.settled("Call Ana."))
        #expect(await eventually { rig.model.transcript.leading == "Call Ana." })
        #expect(rig.model.transcript.provisional.isEmpty, "The correction replaces the dimmed words")
        #expect(rig.chat.draft.isEmpty, "The draft isn't touched while listening")
    }

    @Test("the microphone level reaches the composer while listening, and goes back to 0 when listening ends")
    func levelReachesTheComposer() async {
        let rig = DictationRig()
        await rig.startListening()

        for value: Float in [0.2, 0.8] {
            rig.service.emit(.level(value))
            #expect(await eventually { rig.model.composerDictation().state == .listening(.init(), level: value) })
        }

        await rig.finish { rig.model.done() }
        #expect(rig.model.level == 0)
    }

    @Test(.spec("dictation/tapping-the-text-ends-listening"))
    func tappingTheTextEndsListening() async throws {
        let rig = DictationRig(service: FakeDictationService(finishDelivers: nil))
        await rig.startListening()
        await rig.hear(.settled("Hello"))
        await rig.hear(.provisional("wor"))

        await rig.finish { rig.model.tapTranscript() }

        #expect(rig.chat.draft == "Hello wor")
        let cursor = try #require(rig.model.cursorRequest)
        #expect(cursor.focus, "The field is focused so the text can be edited")
        #expect(cursor.offset == "Hello wor".count, "The cursor is at the end")
        #expect(!rig.service.isListening)
    }

    @Test("done ends listening without bringing up the keyboard")
    func doneDoesNotFocus() async throws {
        let rig = DictationRig()
        await rig.startListening()
        await rig.hear(.settled("Hello"))

        await rig.finish { rig.model.done() }

        #expect(rig.chat.draft == "Hello")
        #expect(try #require(rig.model.cursorRequest).focus == false)
    }

    @Test(.spec("dictation/interruption-keeps-the-text"))
    func interruptionKeepsTheText() async {
        let rig = DictationRig()
        await rig.startListening()
        await rig.hear(.settled("Pick up milk"))
        await rig.hear(.provisional("and eg"))

        rig.service.emit(.interrupted)

        #expect(await eventually { rig.model.phase == .idle })
        #expect(rig.chat.draft == "Pick up milk and eg")
        #expect(rig.model.notice == .stopped)
        #expect(
            rig.model.composerDictation().notice == .stopped, "The composer shows \u{201C}Dictation stopped.\u{201D}")
    }

    @Test(.spec("dictation/going-to-the-background-keeps-the-text"))
    func goingToTheBackgroundKeepsTheText() async {
        let rig = DictationRig()
        await rig.startListening()
        await rig.hear(.settled("Remind me at nine"))

        await rig.finish { rig.model.didEnterBackground() }

        #expect(rig.chat.draft == "Remind me at nine")
        #expect(rig.model.notice == nil)
        #expect(rig.service.calls.contains(.finish), "Capture is stopped")
    }

    @Test(.spec("dictation/recognizer-failure-keeps-the-text"))
    func recognizerFailureKeepsTheText() async {
        let rig = DictationRig()
        await rig.startListening()
        await rig.hear(.settled("Buy bread"))

        rig.service.fail(with: .failed)

        #expect(await eventually { rig.model.phase == .idle })
        #expect(rig.chat.draft == "Buy bread")
        #expect(rig.model.notice == .failed)
        #expect(rig.model.composerDictation().notice == .failed, "The composer says dictation stopped")
    }

    @Test(.spec("dictation/long-silence-ends-listening"))
    func longSilenceEndsListening() async {
        let rig = DictationRig()
        await rig.startListening()
        await rig.hear(.settled("Call Ana"))
        #expect(await rig.clock.waitForSleepers())

        rig.clock.advance(by: .seconds(60))

        #expect(await eventually { rig.model.phase == .idle })
        #expect(rig.chat.draft == "Call Ana")
        #expect(rig.service.calls.contains(.finish))
    }

    @Test(.spec("dictation/pauses-do-not-end-listening"))
    func pausesDoNotEndListening() async {
        let rig = DictationRig()
        await rig.startListening()
        await rig.hear(.settled("Call Ana"))
        #expect(await rig.clock.waitForSleepers())

        rig.clock.advance(by: .seconds(8))
        await rig.hear(.provisional("and"))
        #expect(await rig.clock.waitForSleepers())
        rig.clock.advance(by: .seconds(55))

        try? await Task.sleep(for: .milliseconds(100))
        #expect(rig.model.phase == .listening, "Each word starts the silence over")
        #expect(rig.service.isListening)
        #expect(!rig.service.calls.contains(.finish))
    }
}

// MARK: - Sending and answers

@Suite("Dictation: sending and answers")
@MainActor
struct DictationAndAnswerTests {
    @Test(.spec("dictation/send-while-listening-sends-everything"))
    func sendWhileListeningSendsEverything() async throws {
        let rig = DictationRig()
        await rig.startListening()
        await rig.hear(.settled("Call Ana"))

        rig.model.send()

        #expect(await eventually { rig.runner.inputs.count == 1 })
        #expect(try #require(rig.runner.inputs.first).text == "Call Ana", "Everything said is one message")
        #expect(rig.model.phase == .idle)
        #expect(rig.service.calls.contains(.finish), "Dictation stopped")
        #expect(rig.chat.draft.isEmpty)
    }

    @Test(.spec("dictation/dictating-while-an-answer-streams"))
    func dictatingWhileAnAnswerStreams() async {
        let rig = DictationRig()
        rig.chat.draft = "Tell me a joke"
        rig.chat.send()
        rig.runner.emit(.text("Why did"))
        #expect(await eventually { rig.chat.isStreaming })

        await rig.startListening()
        rig.runner.emit(.text(" the chicken"))

        #expect(rig.model.phase == .listening)
        #expect(rig.chat.isStreaming, "The answer keeps streaming")
        #expect(await eventually { Self.answer(in: rig.chat).contains("Why did the chicken") })
    }

    @Test(.spec("dictation/stopping-the-answer-keeps-listening"))
    func stoppingTheAnswerKeepsListening() async {
        let rig = DictationRig()
        rig.chat.draft = "Tell me a joke"
        rig.chat.send()
        #expect(await eventually { rig.chat.isStreaming })
        await rig.startListening()

        rig.chat.stop()

        #expect(!rig.chat.isStreaming, "The answer stopped")
        #expect(rig.model.phase == .listening, "Listening goes on")
        #expect(rig.service.isListening)
        #expect(!rig.service.calls.contains(.finish))
        await rig.hear(.provisional("and then"))
    }

    private static func answer(in chat: ChatModel) -> String {
        chat.items.compactMap { item -> String? in
            if case .assistant(let text) = item.content { return text }
            return nil
        }
        .joined()
    }
}

// MARK: - Where the words go

@Suite("Dictation: where the words go")
@MainActor
struct DictationInsertionPointTests {
    @Test(.spec("dictation/dictation-inserts-at-the-cursor-with-a-joining-space"))
    func insertsAtTheCursor() async {
        let rig = DictationRig(service: FakeDictationService(finishDelivers: [.settled("for two")]))
        rig.chat.draft = "Book a table"
        rig.model.selectionChanged(12..<12)
        await rig.startListening()

        await rig.finish { rig.model.done() }

        #expect(rig.chat.draft == "Book a table for two")
        #expect(rig.model.cursorRequest?.offset == 20, "The cursor goes after the words")
    }

    @Test(.spec("dictation/dictation-replaces-a-selection"))
    func replacesASelection() async {
        let rig = DictationRig(service: FakeDictationService(finishDelivers: [.settled("three")]))
        rig.chat.draft = "Meet at noon"
        rig.model.selectionChanged(8..<12)
        await rig.startListening()
        rig.model.selectionChanged(0..<0)

        await rig.finish { rig.model.done() }

        #expect(rig.chat.draft == "Meet at three", "A selection change while listening doesn't move the words")
        #expect(rig.model.cursorRequest?.offset == 13)
    }

    @Test("the cursor in the middle of the draft puts the words there, with a space on each side")
    func insertsInTheMiddle() async {
        let rig = DictationRig(service: FakeDictationService(finishDelivers: [.settled("Ana")]))
        rig.chat.draft = "Call tomorrow"
        rig.model.selectionChanged(4..<4)
        await rig.startListening()

        await rig.finish { rig.model.done() }

        #expect(rig.chat.draft == "Call Ana tomorrow")
        #expect(rig.model.cursorRequest?.offset == 8)
    }
}

// MARK: - Devices that can't dictate

@Suite("Dictation: devices that can't dictate")
@MainActor
struct DictationUnavailableTests {
    @Test(.spec("dictation/mic-hidden-on-unsupported-device"))
    func micHiddenOnUnsupportedDevice() async {
        let rig = DictationRig(service: FakeDictationService(isAvailable: false))
        await rig.model.load()

        #expect(rig.model.phase == .unavailable)
        #expect(rig.model.composerDictation().state == .unavailable, "The composer shows no mic")

        rig.model.micTapped()
        rig.model.select(DictationLanguage(identifier: "fr-FR"))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(rig.service.calls.isEmpty, "Nothing asks the device to listen or download")
    }
}
