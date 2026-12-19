internal import Foundation

#if canImport(UIKit)
    internal import UIKit

    /// Speaks to VoiceOver and waits until it has finished.
    public struct SystemDictationAnnouncer: DictationAnnouncer {
        /// Creates the announcer.
        public init() {}

        @MainActor public var isVoiceOverRunning: Bool { UIAccessibility.isVoiceOverRunning }

        @MainActor public func announce(_ text: String) async {
            // Subscribed before posting, so a quick announcement can't finish unseen, and only the end of this
            // announcement counts, not one that something else posted.
            let ends = NotificationCenter.default.notifications(
                named: UIAccessibility.announcementDidFinishNotification
            ).map { $0.userInfo?[UIAccessibility.announcementStringValueUserInfoKey] as? String }
            let finished = Task {
                for await announced in ends where announced == text { return }
            }
            // If VoiceOver never reports the end, capture starts after a few seconds anyway.
            let timeout = Task {
                try? await Task.sleep(for: .seconds(3))
                finished.cancel()
            }
            UIAccessibility.post(notification: .announcement, argument: text)
            await finished.value
            timeout.cancel()
        }
    }

    /// The things dictation asks the system for.
    @MainActor
    public enum SystemDictationSupport {
        /// The active keyboard's language, as a BCP-47 identifier.
        public static func keyboardLanguage() -> String? {
            UITextInputMode.activeInputModes.first?.primaryLanguage
        }

        /// Opens this app's page in Settings.
        public static func openSettings() {
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            UIApplication.shared.open(url)
        }
    }
#else
    /// Speaks to VoiceOver.
    ///
    /// There is none here, so it says nothing.
    public typealias SystemDictationAnnouncer = SilentDictationAnnouncer

    /// The things dictation asks the system for.
    @MainActor
    public enum SystemDictationSupport {
        /// The active keyboard's language.
        public static func keyboardLanguage() -> String? { nil }

        /// Opens this app's page in Settings.
        public static func openSettings() {}
    }
#endif
