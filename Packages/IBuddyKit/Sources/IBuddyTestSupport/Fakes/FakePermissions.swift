public import IBuddyPluginSDK

/// A permissions broker with scripted behavior.
public actor FakePermissions: PermissionsBroker {
    /// What happens when a permission is requested while its status is not determined.
    public enum Behavior: Sendable {
        /// The user allows it.
        case grant
        /// The user denies it.
        case deny
        /// The prompt is never answered: `request` suspends until the task is cancelled.
        case neverAnswer
    }

    private var statuses: [SystemPermission: PermissionStatus]
    private let behavior: Behavior
    /// The permissions that were requested, in order.
    public private(set) var requests: [SystemPermission] = []

    /// Creates a broker.
    ///
    /// Permissions not listed in `statuses` are not determined.
    public init(statuses: [SystemPermission: PermissionStatus] = [:], whenAsked behavior: Behavior = .grant) {
        self.statuses = statuses
        self.behavior = behavior
    }

    public func status(of permission: SystemPermission) async -> PermissionStatus {
        statuses[permission] ?? .notDetermined
    }

    public func request(_ permission: SystemPermission) async -> PermissionResult {
        requests.append(permission)
        switch statuses[permission] ?? .notDetermined {
        case .granted: return .granted
        case .denied, .restricted: return .denied
        case .notDetermined: break
        }
        switch behavior {
        case .grant:
            statuses[permission] = .granted
            return .granted
        case .deny:
            statuses[permission] = .denied
            return .denied
        case .neverAnswer:
            while !Task.isCancelled { await Task.yield() }
            return .needsForeground
        }
    }
}
