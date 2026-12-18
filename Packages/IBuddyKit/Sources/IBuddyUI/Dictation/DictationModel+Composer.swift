internal import IBuddyDesignSystem
import SwiftUI

extension DictationModel {
    /// What the composer shows for this model.
    func composerDictation() -> ComposerDictation {
        let state: ComposerDictation.State =
            switch phase {
            case .unavailable: .unavailable
            case .idle: .idle
            case .preparing: .preparing(progress: downloadProgress)
            case .listening, .finishing:
                .listening(transcript, level: level)
            }
        return ComposerDictation(
            state: state, notice: notice.map(Self.composerNotice),
            languageName: currentLanguage?.displayName ?? "", languageCode: currentLanguage?.shortCode ?? "",
            cursor: cursorRequest.map { .init(offset: $0.offset, focus: $0.focus, token: $0.token) },
            quickMenu: AnyView(DictationQuickMenu(model: self)), onMic: { self.micTapped() }, onDone: { self.done() },
            onLanguage: { self.showAllLanguages() }, onTapTranscript: { self.tapTranscript() },
            onCancelDownload: { self.cancelDownload() }, onNoticeAction: { self.noticeAction() },
            onNoticeDismiss: { self.dismissNotice() }, onSelectionChange: { self.selectionChanged($0) })
    }

    private static func composerNotice(_ notice: Notice) -> ComposerDictation.Notice {
        switch notice {
        case .microphoneDenied: .microphoneDenied
        case .speechDenied: .speechDenied
        case .offline: .offline
        case .downloadFailed: .downloadFailed
        case .stopped: .stopped
        case .failed: .failed
        }
    }
}
