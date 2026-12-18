#if DEBUG
    internal import IBuddyCore
    internal import IBuddyPluginSDK
    internal import SwiftUI

    /// A dictation service that plays a script, for previews.
    ///
    /// It never touches the microphone.
    struct PreviewDictationService: DictationService {
        enum Script { case speaking, silent, needsDownload }

        let script: Script

        var isAvailable: Bool { get async { true } }

        func supportedLanguages() async -> [DictationLanguage] {
            ["en-US", "en-GB", "pt-BR", "es-MX", "ja-JP", "ar-SA"].map { DictationLanguage(identifier: $0) }
        }

        func installState(of language: DictationLanguage) async -> DictationInstallState {
            script == .needsDownload && language.id == "en-US" ? .notInstalled : .installed
        }

        func prepare(_: DictationLanguage) -> AsyncThrowingStream<Double, any Error> {
            AsyncThrowingStream { continuation in
                continuation.yield(0.4)
            }
        }

        func start(language _: DictationLanguage) -> AsyncThrowingStream<DictationEvent, any Error> {
            AsyncThrowingStream { continuation in
                if script == .speaking {
                    continuation.yield(.settled("Call Ana"))
                    continuation.yield(.provisional("and tell her I'm late"))
                }
                continuation.yield(.level(script == .speaking ? 0.6 : 0))
            }
        }

        func finish() async {}
        func cancel() async {}
    }

    struct PreviewPermissions: PermissionsBroker {
        func status(of _: SystemPermission) async -> PermissionStatus { .granted }
        func request(_: SystemPermission) async -> PermissionResult { .granted }
    }

    private struct PreviewMemory: DictationLanguageMemory {
        var recentDictationLocales: [String] { ["en-US", "pt-BR"] }
        func useDictationLocale(_: String) {}
        func forgetDictationLocale(_: String) {}
    }

    /// A chat screen in one dictation state.
    private struct DictationPreview: View {
        @State private var chat = ChatModel(conversationID: UUID(), runner: PreviewTurnRunner())
        @State private var dictation: DictationModel
        let start: Bool
        let notice: DictationModel.Notice?

        init(script: PreviewDictationService.Script, start: Bool, notice: DictationModel.Notice? = nil) {
            let chat = ChatModel(conversationID: UUID(), runner: PreviewTurnRunner())
            _chat = State(initialValue: chat)
            _dictation = State(
                initialValue: DictationModel(
                    chat: chat, service: PreviewDictationService(script: script), permissions: PreviewPermissions(),
                    memory: PreviewMemory(), preferredLanguages: ["en-US"]))
            self.start = start
            self.notice = notice
        }

        var body: some View {
            ChatView(model: chat, dictation: dictation)
                .task {
                    await dictation.load()
                    if let notice { dictation.showNoticeForPreview(notice) }
                    if start { dictation.micTapped() }
                }
        }
    }

    #Preview("Dictation: idle") { DictationPreview(script: .silent, start: false) }
    #Preview("Dictation: listening") { DictationPreview(script: .speaking, start: true) }
    #Preview("Dictation: nothing heard yet") { DictationPreview(script: .silent, start: true) }
    #Preview("Dictation: downloading") { DictationPreview(script: .needsDownload, start: true) }
    #Preview("Dictation: microphone denied") {
        DictationPreview(script: .silent, start: false, notice: .microphoneDenied)
    }
    #Preview("Dictation: offline") { DictationPreview(script: .silent, start: false, notice: .offline) }
    #Preview("Dictation: download failed") {
        DictationPreview(script: .silent, start: false, notice: .downloadFailed)
    }
    #Preview("Dictation: stopped") { DictationPreview(script: .silent, start: false, notice: .stopped) }
    #Preview("Dictation: failed") { DictationPreview(script: .silent, start: false, notice: .failed) }
#endif
