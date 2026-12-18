import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginReminders
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyUI
import os

/// The composition root: the one place that chooses concrete services and wires them together.
///
/// The app creates one and hands it to its views and, through `AppDependencyManager`, to its intents.
/// Nothing else in the app builds services.
final class AppEnvironment: Sendable {
    /// What differs between a normal launch and a test or preview launch.
    struct Configuration: Sendable {
        /// The App Group shared with the extensions, from Info.plist.
        var appGroupID: String?
        /// Keeps everything in memory.
        var inMemory = false
        /// Answers with the mock provider instead of the on-device model.
        ///
        /// Debug builds only.
        var usesMockProvider = false
        /// Plays scripted words instead of listening to the microphone, and grants dictation's permissions.
        ///
        /// Debug builds only.
        var usesMockDictation = false

        /// The configuration for this launch.
        static func current(
            bundle: Bundle = .main, arguments: [String] = ProcessInfo.processInfo.arguments
        ) -> Self {
            var configuration = Self()
            configuration.appGroupID = bundle.object(forInfoDictionaryKey: "IBuddyAppGroupID") as? String
            #if DEBUG
                configuration.usesMockProvider = arguments.contains("--mock-provider")
                configuration.inMemory = arguments.contains("--in-memory")
                configuration.usesMockDictation = arguments.contains("--mock-dictation")
            #endif
            return configuration
        }
    }

    let stack: PersistenceStack
    let preferences: UserPreferences
    let memory: UserMemory
    let permissions: SystemPermissionsBroker
    let dictation: any DictationService
    /// Asks for the microphone and speech recognition, for dictation.
    let dictationPermissions: any PermissionsBroker
    let catalog: PluginCatalog
    let orchestrator: Orchestrator
    let turns: ConversationTurnRunner
    let quickAction: QuickActionRunner
    let handoff: HandoffCoordinator
    let continuation: ForegroundContinuation
    let confirmations: SurfaceConfirmationPresenter
    let sheet: ConfirmationSheetPresenter
    let router: AppRouter
    let notifications: NotificationOpener

    private let log = Logger(subsystem: "dev.ibuddy", category: "app")

    /// Builds the app's services.
    @MainActor
    init(_ configuration: Configuration) throws {
        let stack = try Self.makeStack(configuration)
        let defaults = try Self.makeDefaults(configuration)
        let preferences = UserPreferences(defaults: defaults)
        let memory = UserMemory(defaults: defaults)
        let permissions = SystemPermissionsBroker(adapter: EventKitPermissionAdapter())
        let catalog = Self.makeCatalog(
            permissions: permissions, preferences: preferences, appGroupID: configuration.appGroupID,
            inMemory: configuration.inMemory)
        let sheet = ConfirmationSheetPresenter()
        let confirmations = SurfaceConfirmationPresenter(sheet)
        let orchestrator = Orchestrator(
            catalog: catalog, providers: Self.makeProviders(configuration), confirmations: confirmations,
            alwaysAllow: preferences,
            routing: {
                RoutingConfiguration(mode: preferences.routingMode, defaultProviderID: preferences.defaultProviderID)
            },
            context: ContextAssembler(catalog: catalog, memory: memory, preferences: preferences))
        let turns = ConversationTurnRunner(store: stack.conversations, orchestrator: orchestrator)
        let router = AppRouter()
        let notifications = NotificationOpener { url in Task { @MainActor in router.open(url: url) } }
        let handoff = HandoffCoordinator(
            runner: turns, appConfirmations: sheet, notifier: UserNotificationNotifier(),
            background: SystemBackgroundTasks(system: UIKitBackgroundTime()), appState: UIApplicationState())

        self.stack = stack
        self.preferences = preferences
        self.memory = memory
        self.permissions = permissions
        (self.dictation, self.dictationPermissions) = Self.makeDictation(configuration)
        self.catalog = catalog
        self.orchestrator = orchestrator
        self.turns = turns
        self.handoff = handoff
        self.quickAction = QuickActionRunner(store: stack.conversations, runner: turns, handoff: handoff)
        self.continuation = ForegroundContinuation(store: stack.conversations, permissions: permissions)
        self.confirmations = confirmations
        self.sheet = sheet
        self.router = router
        self.notifications = notifications
    }

    // MARK: Parts

    /// What turns speech into text, and what asks for the permissions it needs.
    ///
    /// Dictation gets a broker of its own, so the microphone is never one of the plugins' permissions.
    private static func makeDictation(_ configuration: Configuration) -> (any DictationService, any PermissionsBroker) {
        #if DEBUG
            if configuration.usesMockDictation { return (ScriptedDictationService(), GrantingPermissions()) }
        #endif
        return (SpeechAnalyzerDictationService(), SystemPermissionsBroker(adapter: SpeechPermissionAdapter()))
    }

    /// Why the environment couldn't be built.
    enum SetupError: Error {
        /// The preferences store couldn't be opened.
        case noPreferencesStore
    }

    /// The preferences store.
    ///
    /// An in-memory launch gets a store of its own, so it never touches the real one.
    private static func makeDefaults(_ configuration: Configuration) throws -> UserDefaults {
        let suite = configuration.inMemory ? "dev.ibuddy.test.\(UUID().uuidString)" : configuration.appGroupID
        guard let defaults = UserDefaults(suiteName: suite ?? "dev.ibuddy.local") else {
            throw SetupError.noPreferencesStore
        }
        return defaults
    }

    private static func makeStack(_ configuration: Configuration) throws -> PersistenceStack {
        if configuration.inMemory { return try PersistenceStack(storeURL: nil) }
        if let id = configuration.appGroupID, let shared = try? PersistenceStack.appGroup(identifier: id) {
            return shared
        }
        // Without the App Group (an unsigned build, for example) the app keeps its own store.
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return try PersistenceStack(storeURL: support.appending(path: "IBuddy.store"))
    }

    private static func makeProviders(_ configuration: Configuration) -> [any LLMProvider] {
        #if DEBUG
            if configuration.usesMockProvider { return [MockProvider()] }
        #endif
        #if canImport(FoundationModels)
            return [
                AppleFoundationModelProvider(
                    factory: SystemLanguageModelFactory(), availabilitySource: SystemLanguageModelAvailability())
            ]
        #else
            return []
        #endif
    }

    private static func makeCatalog(
        permissions: SystemPermissionsBroker, preferences: UserPreferences, appGroupID: String?, inMemory: Bool
    ) -> PluginCatalog {
        let http = URLSessionHTTPClient(
            session: URLSession(configuration: .ephemeral), logSink: SystemLogSink(category: "http"))
        let base = pluginStorageDirectory(appGroupID: appGroupID, inMemory: inMemory)
        let keychain = SystemKeychain()
        return PluginCatalog(
            registrations: [PluginRegistration(RemindersPlugin.self)], isEnabled: { preferences.isPluginEnabled($0) },
            makeContext: { manifest, services in
                LivePluginContext(
                    pluginID: manifest.id, storage: AppGroupPluginStorage(directory: base, pluginID: manifest.id),
                    secrets: KeychainSecretStore(keychain: keychain, namespace: manifest.id),
                    permissions: permissions, http: http, services: services)
            })
    }

    private static func pluginStorageDirectory(appGroupID: String?, inMemory: Bool) -> URL {
        let manager = FileManager.default
        if inMemory { return manager.temporaryDirectory.appending(path: "ibuddy-\(UUID().uuidString)") }
        if let id = appGroupID, let container = manager.containerURL(forSecurityApplicationGroupIdentifier: id) {
            return container
        }
        return manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? manager.temporaryDirectory
    }
}
