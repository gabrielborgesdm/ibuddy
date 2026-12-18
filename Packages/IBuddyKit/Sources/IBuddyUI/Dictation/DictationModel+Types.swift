internal import Foundation
internal import IBuddyCore
internal import IBuddyDesignSystem
public import IBuddyPluginSDK

extension DictationModel {
    /// What dictation is doing.
    public enum Phase: Equatable, Sendable {
        /// The device can't dictate, or it hasn't been checked yet.
        case unavailable
        /// The mic is shown and nothing is happening.
        case idle
        /// A language is downloading.
        case preparing
        /// Listening.
        case listening
        /// Listening has ended and the last words are being collected.
        case finishing
    }

    /// Why listening ended.
    enum Reason {
        case done, tapTranscript, send, languageChange, background, silence
        case interrupted, ended
        case failed(DictationError)

        /// Whether the session is still running and has to be asked to finish.
        var needsFinish: Bool {
            switch self {
            case .done, .tapTranscript, .send, .languageChange, .background, .silence: true
            case .interrupted, .ended, .failed: false
            }
        }

        var notice: Notice? {
            switch self {
            case .interrupted: .stopped
            case .failed(.permissionDenied): .microphoneDenied
            case .failed: .failed
            default: nil
            }
        }

        var focusesField: Bool {
            if case .tapTranscript = self { return true }
            return false
        }
    }

    /// Something to tell the person.
    public enum Notice: Equatable, Sendable {
        case microphoneDenied, speechDenied, offline, downloadFailed, stopped, failed
    }

    /// Where the cursor should go.
    public struct CursorRequest: Equatable, Sendable {
        public let offset: Int
        public let focus: Bool
        public let token: Int
    }
}
