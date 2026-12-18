import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyUI

private func language(_ identifier: String) -> DictationLanguage { DictationLanguage(identifier: identifier) }

// MARK: - Languages

@Suite("Dictation: languages")
@MainActor
struct DictationLanguageTests {
    @Test(.spec("dictation/recent-languages-are-remembered"))
    func recentLanguagesAreRemembered() async throws {
        let suite = "tests.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))

        let first = DictationRig(memory: UserPreferences(defaults: defaults))
        await first.model.load()
        first.model.select(language("pt-BR"))
        #expect(await eventually { first.service.isListening })
        await first.finish { first.model.done() }

        let relaunched = DictationRig(memory: UserPreferences(defaults: defaults))
        await relaunched.model.load()

        #expect(relaunched.model.currentLanguage == language("pt-BR"), "The next dictation uses it")
        #expect(relaunched.model.recentLanguages.first == language("pt-BR"), "It is first under Recent")
        relaunched.model.micTapped()
        #expect(await eventually { relaunched.service.calls.contains(.start(language: "pt-BR")) })
    }

    @Test(.spec("dictation/default-language-follows-the-keyboard"))
    func defaultLanguageFollowsTheKeyboard() async {
        let rig = DictationRig(remembered: [], keyboardLanguage: "es-MX", preferredLanguages: ["pt-BR"])
        await rig.startListening()

        #expect(rig.model.currentLanguage == language("es-MX"))
        #expect(rig.service.calls.contains(.start(language: "es-MX")))
    }

    @Test(.spec("dictation/default-language-falls-back-to-preferred-languages"))
    func defaultLanguageFallsBackToPreferredLanguages() async {
        let rig = DictationRig(remembered: [], keyboardLanguage: "ko-KR", preferredLanguages: ["pt-BR", "en-US"])
        await rig.startListening()

        #expect(rig.model.currentLanguage == language("pt-BR"))
        #expect(rig.service.calls.contains(.start(language: "pt-BR")))
    }

    @Test("with nothing else supported the default is English (United States)")
    func defaultLanguageIsEnglishLast() async {
        let rig = DictationRig(remembered: [], keyboardLanguage: "ko-KR", preferredLanguages: ["nl-NL"])
        await rig.model.load()
        #expect(rig.model.currentLanguage == language("en-US"))
    }

    @Test("a preferred language without a region matches a supported variant of it")
    func preferredLanguageWithoutRegion() async {
        let rig = DictationRig(remembered: [], preferredLanguages: ["fr"])
        await rig.model.load()
        #expect(rig.model.currentLanguage == language("fr-FR"))
    }

    @Test(.spec("dictation/language-no-longer-supported"))
    func languageNoLongerSupported() async {
        let rig = DictationRig(remembered: ["ko-KR", "pt-BR"], preferredLanguages: ["en-US"])
        await rig.model.load()

        #expect(rig.model.currentLanguage == language("pt-BR"), "The next recent language that is supported")
        #expect(!rig.model.recentLanguages.contains(language("ko-KR")))
        #expect(!rig.memory.recentDictationLocales.contains("ko-KR"), "The saved one is dropped")
        #expect(rig.model.notice == nil, "Without an error")

        let onlyGone = DictationRig(remembered: ["ko-KR"], preferredLanguages: ["en-US"])
        await onlyGone.model.load()
        #expect(onlyGone.model.currentLanguage == language("en-US"), "With no other recent language, the default")
        #expect(onlyGone.model.recentLanguages.isEmpty)
    }

    @Test("a language dropped while the app runs falls back to the default when the mic is tapped")
    func languageDroppedWhileRunning() async {
        let rig = DictationRig(remembered: ["en-GB"], preferredLanguages: ["en-US"])
        await rig.model.load()
        #expect(rig.model.currentLanguage == language("en-GB"))
        rig.service.setLanguages(FakeDictationService.sampleLanguages.filter { $0.id != "en-GB" })

        rig.model.micTapped()

        #expect(await eventually { rig.service.calls.contains(.start(language: "en-US")) })
        #expect(!rig.memory.recentDictationLocales.contains("en-GB"))
        #expect(rig.model.notice == nil)
    }

    @Test(.spec("dictation/changing-language-while-listening"))
    func changingLanguageWhileListening() async {
        let rig = DictationRig(remembered: ["en-GB"])
        await rig.startListening()
        #expect(rig.service.calls.contains(.start(language: "en-GB")))
        await rig.hear(.settled("Hello"))

        rig.model.select(language("pt-BR"))

        #expect(await eventually { rig.service.calls.contains(.start(language: "pt-BR")) })
        #expect(rig.chat.draft == "Hello", "What was heard is committed")
        #expect(rig.model.phase == .listening, "Dictation goes on in the new language")
        #expect(rig.model.currentLanguage == language("pt-BR"))
        #expect(
            rig.service.calls == [.start(language: "en-GB"), .finish, .start(language: "pt-BR")],
            "The first session finishes before the second starts")

        await rig.hear(.settled("Olá"))
        await rig.finish { rig.model.done() }
        #expect(rig.chat.draft == "Hello Olá")
    }
}

// MARK: - Downloads

@Suite("Dictation: downloads")
@MainActor
struct DictationDownloadTests {
    @Test(.spec("dictation/language-needs-a-download"))
    func languageNeedsADownload() async {
        let rig = DictationRig(
            service: FakeDictationService(installStates: ["fr-FR": .notInstalled], download: .waits))
        await rig.model.load()

        rig.model.select(language("fr-FR"))
        #expect(await eventually { rig.model.phase == .preparing })
        rig.service.reportProgress(0.4)

        #expect(await eventually { rig.model.downloadProgress == 0.4 })
        #expect(rig.model.composerDictation().state == .preparing(progress: 0.4), "It shows the progress")
        #expect(!rig.service.isListening)

        rig.service.completeDownload(of: language("fr-FR"))

        #expect(await eventually { rig.service.calls.contains(.start(language: "fr-FR")) }, "It starts by itself")
        #expect(rig.model.phase == .listening)
        #expect(!rig.model.notInstalled.contains("fr-FR"))
    }

    @Test(.spec("dictation/cancel-the-download-wait"))
    func cancelTheDownloadWait() async {
        let rig = DictationRig(
            service: FakeDictationService(installStates: ["fr-FR": .notInstalled], download: .waits))
        await rig.model.load()
        rig.model.select(language("fr-FR"))
        #expect(await eventually { rig.model.phase == .preparing })

        rig.model.cancelDownload()

        #expect(rig.model.phase == .idle)
        #expect(rig.model.composerDictation().state == .idle)
        #expect(await eventually { rig.service.calls.contains(.cancelledPreparation(language: "fr-FR")) })
        rig.service.completeDownload(of: language("fr-FR"))
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!rig.service.isListening, "It doesn't start when the download finishes")
        #expect(rig.model.phase == .idle)
    }

    @Test(.spec("dictation/offline-download"))
    func offlineDownload() async {
        let rig = DictationRig(
            service: FakeDictationService(installStates: ["fr-FR": .notInstalled], isOffline: true))
        rig.chat.draft = "Book a table"
        await rig.model.load()

        rig.model.select(language("fr-FR"))

        #expect(await eventually { rig.model.notice == .offline })
        #expect(rig.model.phase == .idle)
        #expect(rig.chat.draft == "Book a table")
        #expect(!rig.service.isListening)
    }

    @Test(.spec("dictation/download-fails"))
    func downloadFails() async {
        let rig = DictationRig(
            service: FakeDictationService(
                installStates: ["fr-FR": .notInstalled], download: .fails(.assetDownloadFailed, after: [0.3])))
        rig.chat.draft = "Book a table"
        await rig.model.load()
        rig.model.select(language("fr-FR"))

        #expect(await eventually { rig.model.notice == .downloadFailed })
        #expect(rig.model.composerDictation().notice == .downloadFailed, "The notice offers Try Again")
        #expect(rig.chat.draft == "Book a table")

        rig.model.noticeAction()

        #expect(await eventually { rig.service.calls.filter { $0 == .prepare(language: "fr-FR") }.count == 2 })
    }
}

// MARK: - Permissions

/// The system's answers for microphone and speech recognition, and the prompts it showed.
private actor SpeechSystem: SystemPermissionAdapter {
    private var statuses: [SystemPermission: PermissionStatus]
    private let answer: PermissionPromptResult
    private(set) var prompts: [SystemPermission] = []

    init(statuses: [SystemPermission: PermissionStatus] = [:], answer: PermissionPromptResult = .granted) {
        self.statuses = statuses
        self.answer = answer
    }

    func status(of permission: SystemPermission) async -> PermissionStatus { statuses[permission] ?? .notDetermined }

    func requestAccess(to permission: SystemPermission) async -> PermissionPromptResult {
        prompts.append(permission)
        statuses[permission] = answer == .granted ? .granted : .denied
        return answer
    }
}

@Suite("Dictation: permissions")
@MainActor
struct DictationPermissionTests {
    private static func broker(_ speech: SpeechSystem) -> SystemPermissionsBroker {
        SystemPermissionsBroker(adapter: speech)
    }

    @Test(.spec("dictation/first-tap-asks-for-permission"))
    func firstTapAsksForPermission() async {
        let speech = SpeechSystem()
        let rig = DictationRig(permissions: Self.broker(speech))
        await rig.model.load()
        #expect(await speech.prompts.isEmpty, "Nothing is asked before the tap")

        rig.model.micTapped()

        #expect(await eventually { rig.service.isListening }, "Listening starts once both are granted")
        #expect(await speech.prompts == [.microphone, .speech], "The system prompts, with no screen before them")
    }

    @Test(.spec("dictation/microphone-denied"))
    func microphoneDenied() async {
        let speech = SpeechSystem(statuses: [.microphone: .denied])
        let opened = Mutex(0)
        let rig = DictationRig(
            permissions: Self.broker(speech),
            openSettings: { opened.withLock { $0 += 1 } })
        await rig.model.load()

        for _ in 0..<2 {
            rig.model.micTapped()
            #expect(await eventually { rig.model.notice == .microphoneDenied })
            #expect(rig.model.composerDictation().notice == .microphoneDenied)
            rig.model.dismissNotice()
        }

        #expect(!rig.service.isListening)
        #expect(rig.service.calls.isEmpty)
        #expect(await speech.prompts.isEmpty, "A denied permission isn't asked for again")
        rig.model.micTapped()
        #expect(await eventually { rig.model.notice == .microphoneDenied })
        rig.model.noticeAction()
        #expect(opened.withLock { $0 } == 1, "Open Settings goes to Settings")
    }

    @Test("speech recognition denied is reported as denied too")
    func speechDenied() async {
        let speech = SpeechSystem(statuses: [.microphone: .granted, .speech: .denied])
        let rig = DictationRig(permissions: Self.broker(speech))
        await rig.model.load()

        rig.model.micTapped()

        #expect(await eventually { rig.model.notice == .speechDenied })
        #expect(!rig.service.isListening)
    }

    @Test("a prompt the user answers with no is reported as denied")
    func userSaysNo() async {
        let speech = SpeechSystem(answer: .denied)
        let rig = DictationRig(permissions: Self.broker(speech))
        await rig.model.load()

        rig.model.micTapped()

        #expect(await eventually { rig.model.notice == .microphoneDenied })
        #expect(await speech.prompts == [.microphone], "Speech isn't asked for once the microphone is refused")
    }
}

// MARK: - VoiceOver

/// An announcer for a running VoiceOver, whose announcement ends when the test says so.
@MainActor
private final class HeldAnnouncer: DictationAnnouncer {
    private(set) var announced: [String] = []
    private var finish: CheckedContinuation<Void, Never>?

    var isVoiceOverRunning: Bool { true }

    func announce(_ text: String) async {
        announced.append(text)
        await withCheckedContinuation { finish = $0 }
    }

    var isSpeaking: Bool { finish != nil }

    func endAnnouncement() {
        finish?.resume()
        finish = nil
    }
}

@Suite("Dictation: VoiceOver")
@MainActor
struct DictationVoiceOverTests {
    @Test(.spec("dictation/voiceover-doesn-t-hear-itself"))
    func voiceOverDoesNotHearItself() async {
        let announcer = HeldAnnouncer()
        let rig = DictationRig(announcer: announcer)
        await rig.model.load()

        rig.model.micTapped()

        #expect(await eventually { announcer.isSpeaking })
        #expect(announcer.announced == ["Listening"])
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!rig.service.calls.contains(.start(language: "en-US")), "Capture waits for the announcement")

        announcer.endAnnouncement()

        #expect(await eventually { rig.service.isListening }, "Capture starts after the announcement ends")
        await rig.hear(.provisional("call An"))
        await rig.hear(.provisional("call Ana"))
        #expect(announcer.announced == ["Listening"], "Provisional words aren't announced")
    }
}
