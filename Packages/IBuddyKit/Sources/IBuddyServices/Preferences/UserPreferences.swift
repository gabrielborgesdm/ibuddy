public import Foundation
public import IBuddyCore
internal import Synchronization

/// The user's settings, stored in the app group so the app and its extensions agree.
public final class UserPreferences: @unchecked Sendable {  // SAFETY: UserDefaults is thread-safe.
    private let defaults: UserDefaults
    /// Held while a stored list is read, changed and written back, so two changes can't lose each other.
    private let listsLock = Mutex(())

    private enum Key {
        static let alwaysAllowed = "preferences.alwaysAllowedTools"
        static let disabledPlugins = "preferences.disabledPlugins"
        static let routingMode = "preferences.routingMode"
        static let defaultProvider = "preferences.defaultProviderID"
        static let memoryCloudConsent = "preferences.memoryCloudConsent"
        static let recentDictationLocales = "dictation.recentLocales"
        static let chatGPTModel = "chatgpt.model"
        static let chatGPTContextWindow = "chatgpt.contextWindow"
        static let chatGPTWelcomeShown = "chatgpt.welcomeShown"
        static let chatGPTEndReason = "chatgpt.endReason"
        static let chatGPTInstalled = "chatgpt.installed"
    }

    /// Creates preferences backed by `defaults`.
    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The preferences stored in the app group `identifier`.
    public static func appGroup(identifier: String) -> Self? {
        UserDefaults(suiteName: identifier).map { Self(defaults: $0) }
    }

    /// The write tools the user chose to always allow, keyed by their stable ids.
    public var alwaysAllowedTools: Set<ToolID> {
        Set((defaults.stringArray(forKey: Key.alwaysAllowed) ?? []).compactMap { ToolID(rawValue: $0) })
    }

    /// Allows or stops always allowing a tool.
    public func setAlwaysAllowed(_ allowed: Bool, for tool: ToolID) {
        listsLock.withLock { _ in
            var tools = alwaysAllowedTools
            if allowed { tools.insert(tool) } else { tools.remove(tool) }
            defaults.set(tools.map(\.rawValue).sorted(), forKey: Key.alwaysAllowed)
        }
    }

    /// Whether a plugin is enabled.
    ///
    /// Plugins are enabled until the user turns them off.
    public func isPluginEnabled(_ pluginID: String) -> Bool {
        !(defaults.stringArray(forKey: Key.disabledPlugins) ?? []).contains(pluginID)
    }

    /// Enables or disables a plugin.
    ///
    /// Its data is kept either way.
    public func setPluginEnabled(_ enabled: Bool, pluginID: String) {
        listsLock.withLock { _ in
            var disabled = Set(defaults.stringArray(forKey: Key.disabledPlugins) ?? [])
            if enabled { disabled.remove(pluginID) } else { disabled.insert(pluginID) }
            defaults.set(disabled.sorted(), forKey: Key.disabledPlugins)
        }
    }

    /// How models are chosen.
    ///
    /// The default is ``RoutingMode/userDefault``. A stored choice is read unchanged.
    public var routingMode: RoutingMode {
        get { defaults.string(forKey: Key.routingMode).flatMap(RoutingMode.init(rawValue:)) ?? .userDefault }
        set { defaults.set(newValue.rawValue, forKey: Key.routingMode) }
    }

    /// The provider the user picked as their default.
    public var defaultProviderID: ProviderID? {
        get { defaults.string(forKey: Key.defaultProvider).map { ProviderID($0) } }
        set { defaults.set(newValue?.rawValue, forKey: Key.defaultProvider) }
    }

    /// The ChatGPT model the user chose, as the slug the API expects.
    public var chatGPTModel: String? {
        get { defaults.string(forKey: Key.chatGPTModel) }
        set { defaults.set(newValue, forKey: Key.chatGPTModel) }
    }

    /// The context window, in tokens, of the ChatGPT model the user chose, when the model list gave one.
    public var chatGPTContextWindow: Int? {
        get { defaults.object(forKey: Key.chatGPTContextWindow) as? Int }
        set { defaults.set(newValue, forKey: Key.chatGPTContextWindow) }
    }

    /// Whether the user tapped Continue on the ChatGPT welcome sheet.
    public var chatGPTWelcomeShown: Bool {
        get { defaults.bool(forKey: Key.chatGPTWelcomeShown) }
        set { defaults.set(newValue, forKey: Key.chatGPTWelcomeShown) }
    }

    /// Why the last ChatGPT session ended without the user signing out, for Settings to explain.
    public var chatGPTEndReason: UnavailableReason? {
        get {
            defaults.data(forKey: Key.chatGPTEndReason).flatMap {
                try? JSONDecoder().decode(UnavailableReason.self, from: $0)
            }
        }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.chatGPTEndReason) }
    }

    /// Whether this install has run the ChatGPT launch check, which signs out a session left by an earlier install.
    public var chatGPTInstalled: Bool {
        get { defaults.bool(forKey: Key.chatGPTInstalled) }
        set { defaults.set(newValue, forKey: Key.chatGPTInstalled) }
    }

    /// Whether profile memory may be sent to cloud models.
    ///
    /// The default is allowed.
    public var memoryCloudConsent: Bool {
        get { defaults.object(forKey: Key.memoryCloudConsent) as? Bool ?? true }
        set { defaults.set(newValue, forKey: Key.memoryCloudConsent) }
    }
}

extension UserPreferences: DictationLanguageMemory {
    public var recentDictationLocales: [String] {
        defaults.stringArray(forKey: Key.recentDictationLocales) ?? []
    }

    public func useDictationLocale(_ identifier: String) {
        listsLock.withLock { _ in
            var recent = recentDictationLocales.filter { $0 != identifier }
            recent.insert(identifier, at: 0)
            defaults.set(Array(recent.prefix(DictationLanguageMemoryLimit.count)), forKey: Key.recentDictationLocales)
        }
    }

    public func forgetDictationLocale(_ identifier: String) {
        listsLock.withLock { _ in
            defaults.set(recentDictationLocales.filter { $0 != identifier }, forKey: Key.recentDictationLocales)
        }
    }
}
