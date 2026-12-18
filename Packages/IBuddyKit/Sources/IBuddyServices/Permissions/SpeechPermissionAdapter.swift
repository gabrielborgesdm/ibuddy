internal import AVFAudio
public import IBuddyPluginSDK
internal import Speech

/// Asks the system for microphone and speech recognition access, which dictation needs.
///
/// Dictation has its own ``SystemPermissionsBroker`` with this adapter. The plugins' broker never gets it, so no
/// plugin can ask for the microphone. Any other permission is unavailable here.
public struct SpeechPermissionAdapter: SystemPermissionAdapter {
    /// Creates the adapter.
    public init() {}

    public func status(of permission: SystemPermission) async -> PermissionStatus {
        switch permission {
        case .microphone: Self.microphoneStatus()
        case .speech: Self.speechStatus()
        default: .notDetermined
        }
    }

    private static func microphoneStatus() -> PermissionStatus {
        switch AVAudioApplication.shared.recordPermission {
        case .undetermined: .notDetermined
        case .denied: .denied
        case .granted: .granted
        @unknown default: .denied
        }
    }

    private static func speechStatus() -> PermissionStatus {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .notDetermined: .notDetermined
        case .restricted: .restricted
        case .denied: .denied
        case .authorized: .granted
        @unknown default: .denied
        }
    }

    public func requestAccess(to permission: SystemPermission) async -> PermissionPromptResult {
        switch permission {
        case .microphone:
            return await AVAudioApplication.requestRecordPermission() ? .granted : .denied
        case .speech:
            let status = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
            return status == .authorized ? .granted : .denied
        default:
            return .unavailable
        }
    }
}
