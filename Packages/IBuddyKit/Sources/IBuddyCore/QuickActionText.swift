internal import Foundation

/// What a quick action says when the answer isn't simply the model's.
///
/// These are spoken by Siri and shown by Shortcuts, so they are short, plain sentences.
public enum QuickActionText {
    /// The turn needs `permission`, which can only be asked for in the app.
    public static func needsAccess(to permission: String) -> String {
        localized("quickAction.needsAccess \(permission)")
    }

    /// The turn ran out of time and carries on in the app.
    public static var handoff: String { localized("quickAction.handoff") }

    /// The user said no, and the model had nothing to add.
    public static var declined: String { localized("quickAction.declined") }

    /// The turn finished without saying anything.
    public static var noAnswer: String { localized("quickAction.noAnswer") }

    /// The turn was stopped.
    public static var stopped: String { localized("quickAction.stopped") }

    /// What to add after an explanation of something only the app can fix.
    public static var openApp: String { localized("quickAction.openApp") }

    /// What to add after saying why a provider couldn't answer, when IBuddy can finish the request.
    public static var finishInApp: String { localized("quickAction.finishInApp") }
}
