import IBuddyAgent
import UIKit

/// Asks UIKit for background time.
struct UIKitBackgroundTime: BackgroundTimeSystem {
    func begin(named name: String, expiration: @escaping @Sendable () -> Void) async -> Int {
        await MainActor.run {
            UIApplication.shared.beginBackgroundTask(withName: name, expirationHandler: expiration).rawValue
        }
    }

    func end(_ id: Int) async {
        await MainActor.run { UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: id)) }
    }
}

/// Whether the app is on screen, through UIKit.
struct UIApplicationState: AppStateProviding {
    func isAppActive() async -> Bool {
        await MainActor.run { UIApplication.shared.applicationState == .active }
    }
}
