public import IBuddyPluginSDK

#if os(iOS)
    internal import AVFoundation
#endif

/// Tells whether the camera can be used, for attaching a photo.
///
/// The composer has its own ``SystemPermissionsBroker`` with this adapter. The plugins' broker never gets it.
/// Any other permission is unavailable here. The camera picker shows the system prompt itself, so this adapter
/// only reads the status.
public struct CameraPermissionAdapter: SystemPermissionAdapter {
    /// Creates the adapter.
    public init() {}

    public func status(of permission: SystemPermission) async -> PermissionStatus {
        #if os(iOS)
            guard permission == .camera else { return .notDetermined }
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .notDetermined: return .notDetermined
            case .restricted: return .restricted
            case .denied: return .denied
            case .authorized: return .granted
            @unknown default: return .denied
            }
        #else
            return .notDetermined
        #endif
    }

    public func requestAccess(to permission: SystemPermission) async -> PermissionPromptResult {
        #if os(iOS)
            guard permission == .camera else { return .unavailable }
            return await AVCaptureDevice.requestAccess(for: .video) ? .granted : .denied
        #else
            return .unavailable
        #endif
    }
}
