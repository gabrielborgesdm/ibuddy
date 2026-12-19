import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyUI

private func language(_ identifier: String) -> DictationLanguage { DictationLanguage(identifier: identifier) }

/// A dictation model wired to fakes, with a draft it writes into.
@MainActor
struct DictationRig {
    let conversationID = UUID()
    let runner = PreviewTurnRunner()
    let chat: ChatModel
    let service: FakeDictationService
    let clock = FakeClock()
    let memory: any DictationLanguageMemory
    let model: DictationModel

    init(
        service: FakeDictationService = FakeDictationService(), remembered: [String] = ["en-US"],
        memory: (any DictationLanguageMemory)? = nil, permissions: any PermissionsBroker = FakePermissions(),
        announcer: any DictationAnnouncer = SilentDictationAnnouncer(), keyboardLanguage: String? = nil,
        preferredLanguages: [String] = ["en-US"], openSettings: @escaping @MainActor () -> Void = {}
    ) {
        chat = ChatModel(conversationID: conversationID, runner: runner)
        self.service = service
        let memory = memory ?? InMemoryDictationMemory(remembered)
        self.memory = memory
        model = DictationModel(
            chat: chat, service: service, permissions: permissions, memory: memory, clock: clock,
            announcer: announcer, keyboardLanguage: { keyboardLanguage }, preferredLanguages: preferredLanguages,
            openSettings: openSettings)
    }

    /// Loads the model and starts listening.
    func startListening() async {
        await model.load()
        model.micTapped()
        #expect(await eventually { service.isListening }, "The service is listening")
    }

    /// Stops through `stop` and lets the one-second wait for the last words run out if it has to.
    func finish(by stop: () -> Void) async {
        stop()
        for _ in 0..<5 where await !eventually(timeout: .milliseconds(200), { model.phase == .idle }) {
            clock.advance(by: .seconds(1))
        }
        #expect(model.phase == .idle)
    }

    /// Sends `event` and waits until the model has shown it.
    func hear(_ event: DictationEvent) async {
        service.emit(event)
        switch event {
        case .provisional(let text):
            #expect(await eventually { model.transcript.provisional.hasSuffix(text) })
        case .settled(let text):
            #expect(
                await eventually { model.transcript.provisional.isEmpty && model.transcript.leading.hasSuffix(text) })
        default:
            break
        }
    }
}

@Suite("DictationModel")
@MainActor
struct DictationModelTests {
    @Test("a correction that arrives while finishing replaces the provisional text instead of repeating it")
    func lateCorrectionIsNotDuplicated() async {
        let rig = DictationRig(service: FakeDictationService(finishDelivers: [.settled("Call Ana.")]))
        await rig.startListening()
        rig.service.emit(.provisional("call An"))
        #expect(await eventually { rig.model.transcript.provisional == "call An" })

        await rig.finish { rig.model.done() }

        #expect(rig.chat.draft == "Call Ana.")
    }

    @Test("settled text then a correction of the next words never repeats what settled")
    func settledTextIsKept() async {
        let rig = DictationRig(service: FakeDictationService(finishDelivers: [.settled("for two.")]))
        await rig.startListening()
        rig.service.emit(.provisional("book"))
        rig.service.emit(.settled("Book a table"))
        rig.service.emit(.provisional("for"))
        #expect(await eventually { rig.model.transcript.provisional == " for" })

        await rig.finish { rig.model.done() }

        #expect(rig.chat.draft == "Book a table for two.")
    }

    @Test("provisional text is kept as it stands when its correction doesn't arrive within a second")
    func provisionalTextIsKeptAfterTheWait() async {
        let rig = DictationRig(service: FakeDictationService(finishDelivers: nil))
        await rig.startListening()
        rig.service.emit(.settled("Pick up milk"))
        rig.service.emit(.provisional("and eg"))
        #expect(await eventually { rig.model.transcript.provisional == " and eg" })

        rig.model.done()
        #expect(await eventually { rig.service.calls.contains(.finish) })
        #expect(await rig.clock.waitForSleepers(1))
        rig.clock.advance(by: .milliseconds(999))
        try? await Task.sleep(for: .milliseconds(20))
        #expect(rig.model.phase == .finishing, "The model waits a full second for the correction")
        #expect(rig.chat.draft.isEmpty, "The draft is untouched until the text is committed")

        rig.clock.advance(by: .milliseconds(1))
        #expect(await eventually { rig.model.phase == .idle }, "After one second the words stand as they are")
        #expect(rig.chat.draft == "Pick up milk and eg")
        #expect(rig.service.calls.last == .cancel, "The session that never answered is stopped")
    }

    @Test("a correction that arrives within the second is used")
    func correctionWithinTheWaitIsUsed() async {
        let rig = DictationRig(service: FakeDictationService(finishDelivers: nil))
        await rig.startListening()
        rig.service.emit(.provisional("and eg"))
        #expect(await eventually { rig.model.transcript.provisional == "and eg" })

        rig.model.done()
        #expect(await eventually { rig.service.calls.contains(.finish) })
        rig.service.emit(.settled("And eggs."))
        rig.service.endSession()

        #expect(await eventually { rig.model.phase == .idle })
        #expect(rig.chat.draft == "And eggs.")
    }

    @Test("words are added at the end of a draft that was never focused, joined with a space")
    func addsToTheEndOfTheDraft() async {
        let rig = DictationRig(service: FakeDictationService(finishDelivers: [.settled("for two")]))
        rig.chat.draft = "Book a table"
        await rig.startListening()

        await rig.finish { rig.model.done() }

        #expect(rig.chat.draft == "Book a table for two")
    }
}

// MARK: - Leaving the chat

/// Permissions whose first prompt stays open until the test answers it.
private final class HeldPermissions: PermissionsBroker {
    private let state = Mutex<(waiting: [CheckedContinuation<PermissionResult, Never>], granted: Bool)>(([], false))

    var isAsking: Bool { state.withLock { !$0.waiting.isEmpty } }

    func status(of _: SystemPermission) async -> PermissionStatus { .notDetermined }

    func request(_: SystemPermission) async -> PermissionResult {
        await withCheckedContinuation { continuation in
            let granted = state.withLock { state in
                if !state.granted { state.waiting.append(continuation) }
                return state.granted
            }
            if granted { continuation.resume(returning: .granted) }
        }
    }

    /// Answers yes, now and to every later prompt.
    func grant() {
        let waiting = state.withLock { state in
            state.granted = true
            defer { state.waiting = [] }
            return state.waiting
        }
        for continuation in waiting { continuation.resume(returning: .granted) }
    }
}

@Suite("Dictation: leaving the chat")
@MainActor
struct DictationStopTests {
    @Test("leaving while listening stops the microphone and keeps what was heard in the draft")
    func stopWhileListening() async {
        let rig = DictationRig(service: FakeDictationService(finishDelivers: [.settled("Call Ana.")]))
        await rig.startListening()
        rig.service.emit(.provisional("call an"))
        #expect(await eventually { rig.model.transcript.provisional == "call an" })

        await rig.finish { Task { await rig.model.stop() } }

        #expect(rig.service.calls.contains(.finish), "Capture stops")
        #expect(!rig.service.isListening)
        #expect(rig.chat.draft == "Call Ana.", "The words are kept")
    }

    @Test("leaving while a language downloads stops the download, and listening never starts")
    func stopDuringADownload() async {
        let rig = DictationRig(service: FakeDictationService(installStates: ["fr-FR": .notInstalled], download: .waits))
        await rig.model.load()
        rig.model.select(language("fr-FR"))
        #expect(await eventually { rig.model.phase == .preparing })

        await rig.model.stop()
        #expect(await eventually { rig.service.calls.contains(.cancelledPreparation(language: "fr-FR")) })
        #expect(rig.model.phase == .idle)

        // A download that still finishes after that doesn't start listening.
        rig.service.completeDownload(of: language("fr-FR"))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!rig.service.calls.contains(.start(language: "fr-FR")), "Nothing listens after the chat is gone")
    }

    @Test("leaving while the permission prompt is open means listening never starts, even if access is granted")
    func stopWhileAskingForPermission() async {
        let permissions = HeldPermissions()
        let rig = DictationRig(permissions: permissions)
        await rig.model.load()
        rig.model.micTapped()
        #expect(await eventually { permissions.isAsking })

        await rig.model.stop()
        permissions.grant()
        try? await Task.sleep(for: .milliseconds(50))

        #expect(rig.service.calls.isEmpty, "Nothing listens after the chat is gone")
        #expect(rig.model.phase == .idle)
    }

    @Test("leaving while the language changes means listening doesn't start again in the new language")
    func stopDuringALanguageChange() async {
        let rig = DictationRig(service: FakeDictationService(finishDelivers: nil))
        await rig.startListening()

        rig.model.select(language("fr-FR"))
        #expect(await eventually { rig.model.phase == .finishing })
        await rig.finish { Task { await rig.model.stop() } }
        try? await Task.sleep(for: .milliseconds(50))

        #expect(!rig.service.calls.contains(.start(language: "fr-FR")))
        #expect(!rig.service.isListening)
    }
}

// MARK: - What nobody can see on a device

@Suite("Dictation stays on the device")
@MainActor
struct DictationPrivacyTests {
    @Test(.spec("dictation/nothing-is-sent-or-saved-while-dictating"))
    func nothingIsSentOrSaved() async throws {
        let rig = DictationRig(service: FakeDictationService(finishDelivers: [.settled("Call Ana.")]))
        await rig.startListening()
        rig.service.emit(.provisional("call Ana"))
        rig.service.emit(.level(0.7))

        await rig.finish { rig.model.done() }

        #expect(rig.chat.draft == "Call Ana.")
        #expect(rig.runner.inputs.isEmpty, "No request is made to any model")
        #expect(rig.runner.resumeCount == 0)
        #expect(rig.chat.items.isEmpty, "Nothing is added to the conversation, so nothing is saved")
        #expect(!rig.chat.isStreaming)
        // That no audio is written to disk is checked by scripts/check-architecture.swift, which rejects file and
        // network APIs in the dictation code.
    }

    @Test(.spec("dictation/sent-dictation-follows-the-same-routing-as-typed-text"))
    func sentDictationIsRoutedLikeTypedText() async throws {
        let dictated = DictationRig(service: FakeDictationService(finishDelivers: [.settled("Call Ana.")]))
        await dictated.startListening()
        dictated.service.emit(.provisional("call Ana"))
        dictated.model.send()
        #expect(await eventually { dictated.runner.inputs.count == 1 })

        let typedRunner = PreviewTurnRunner()
        let typed = ChatModel(conversationID: dictated.conversationID, runner: typedRunner)
        typed.draft = "Call Ana."
        typed.send()

        let sent = try #require(dictated.runner.inputs.first)
        let expected = try #require(typedRunner.inputs.first)
        #expect(sent.text == expected.text)
        #expect(sent.conversationID == expected.conversationID)
        #expect(sent.surface == expected.surface)
        #expect(sent.stepLimit == expected.stepLimit)
        #expect(sent.deadline == expected.deadline)
        #expect(dictated.chat.items.count == typed.items.count)
        guard case .user(let sentText, _)? = dictated.chat.items.first?.content,
            case .user(let typedText, _)? = typed.items.first?.content
        else {
            Issue.record("Both conversations start with the user's message")
            return
        }
        #expect(sentText == typedText)
    }
}
