import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginCalendar
import IBuddyPluginReminders
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyUI
import UIKit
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
        /// Signs in to a scripted ChatGPT account instead of OpenAI, and offers no ChatGPT provider.
        ///
        /// Debug builds only.
        var usesMockChatGPT = false
        /// With `usesMockChatGPT`, the scripted account hasn't accepted the welcome sheet yet, so Settings shows it.
        var mockChatGPTShowsWelcome = false
        /// With `usesMockProvider`, the mock model can't answer, so a message stops with a warning card.
        var mockProviderIsUnavailable = false
        /// With `usesMockProvider`, the mock model answers slowly and at length, for the scrolling tests.
        var mockProviderAnswersSlowly = false
        /// With `usesMockProvider`, the mock model searches the web three times, then answers citing two pages.
        var mockProviderSearches = false
        /// With `inMemory`, the store starts with the UI tests' saved conversations.
        var seedsConversations = false
        /// With `usesMockProvider`, Calendar runs over a fake calendar, and the mock model lists its week.
        var usesMockCalendar = false
        /// With ``usesMockCalendar``, the scripted model adds an event with a long title, so the confirmation is long.
        var mockCalendarAddsAnEvent = false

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
                configuration.usesMockChatGPT = arguments.contains("--mock-chatgpt")
                configuration.mockChatGPTShowsWelcome = arguments.contains("--mock-chatgpt-welcome")
                configuration.mockProviderIsUnavailable = arguments.contains("--mock-provider-unavailable")
                configuration.mockProviderAnswersSlowly = arguments.contains("--mock-slow-answer")
                configuration.mockProviderSearches = arguments.contains("--mock-web-search")
                configuration.seedsConversations = arguments.contains("--seed-chat")
                configuration.usesMockCalendar = arguments.contains("--mock-calendar")
                configuration.mockCalendarAddsAnEvent = arguments.contains("--mock-calendar-add")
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
    /// The ChatGPT account, or a scripted one for UI tests.
    let chatGPT: any ChatGPTAccountControlling
    /// The real ChatGPT account behind `chatGPT`, or `nil` when UI tests script it.
    private let liveChatGPT: ChatGPTAccount?
    /// What Settings and the chat's warnings use to sign in to ChatGPT.
    let chatGPTSettings: ChatGPTSettingsModel
    let orchestrator: Orchestrator
    /// Names the models from Settings and the ChatGPT account.
    let models: PreferencesModelDirectory
    /// Says which model a conversation uses and what each model can do.
    let routing: StoredConversationRouting
    /// Prepares attachments on the device.
    let attachmentPreparer: any AttachmentPreparing
    /// Says whether the camera can be used, for attaching a photo.
    ///
    /// Plugins never get it.
    let cameraPermissions: any PermissionsBroker = SystemPermissionsBroker(adapter: CameraPermissionAdapter())
    /// The launch work on saved data: sweeping attachment files nothing references, and saving the default model into
    /// conversations from before.
    ///
    /// Anything that creates a draft waits for it.
    let storageReady: Task<Void, Never>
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
            configuration, permissions: permissions, preferences: preferences)
        let sheet = ConfirmationSheetPresenter()
        let confirmations = SurfaceConfirmationPresenter(sheet)
        let (chatGPT, liveChatGPT) = Self.makeChatGPT(configuration, preferences: preferences)
        let routing = Self.makeRouting(preferences)
        let orchestrator = Orchestrator(
            catalog: catalog,
            providers: Self.makeProviders(configuration, chatGPT: liveChatGPT),
            confirmations: confirmations,
            alwaysAllow: preferences,
            routing: routing,
            context: ContextAssembler(catalog: catalog, memory: memory, preferences: preferences),
            router: Self.makeToolRouter(), attachments: stack.attachments)
        let models = PreferencesModelDirectory(preferences: preferences, chatGPT: chatGPT)
        let turns = ConversationTurnRunner(store: stack.conversations, orchestrator: orchestrator, models: models)
        let router = AppRouter()
        let notifications = NotificationOpener { url in Task { @MainActor in router.open(url: url) } }
        let handoff = Self.makeHandoff(turns: turns, sheet: sheet)

        self.stack = stack
        self.preferences = preferences
        self.memory = memory
        self.permissions = permissions
        (self.dictation, self.dictationPermissions) = Self.makeDictation(configuration)
        self.catalog = catalog
        self.chatGPT = chatGPT
        self.liveChatGPT = liveChatGPT
        self.chatGPTSettings = ChatGPTSettingsModel(
            account: chatGPT, openURL: { UIApplication.shared.open($0) })
        self.orchestrator = orchestrator
        self.models = models
        self.routing = StoredConversationRouting(
            store: stack.conversations, orchestrator: orchestrator, routing: routing, models: models)
        self.attachmentPreparer = AttachmentPreparer()
        self.storageReady = Self.makeStorageReady(configuration, stack: stack, preferences: preferences, models: models)
        self.turns = turns
        self.handoff = handoff
        self.quickAction = QuickActionRunner(store: stack.conversations, runner: turns, handoff: handoff)
        self.continuation = ForegroundContinuation(store: stack.conversations, permissions: permissions)
        self.confirmations = confirmations
        self.sheet = sheet
        self.router = router
        self.notifications = notifications
    }
}

// MARK: Launch work

extension AppEnvironment {
    private static func makeRouting(_ preferences: UserPreferences) -> @Sendable () -> RoutingConfiguration {
        { RoutingConfiguration(mode: preferences.routingMode, defaultProviderID: preferences.defaultProviderID) }
    }

    @MainActor
    private static func makeHandoff(
        turns: ConversationTurnRunner, sheet: ConfirmationSheetPresenter
    )
        -> HandoffCoordinator
    {
        HandoffCoordinator(
            runner: turns, appConfirmations: sheet, notifier: UserNotificationNotifier(),
            background: SystemBackgroundTasks(system: UIKitBackgroundTime()), appState: UIApplicationState())
    }

    /// Seeds the debug conversations when asked, then prepares the store.
    private static func makeStorageReady(
        _ configuration: Configuration, stack: PersistenceStack, preferences: UserPreferences,
        models: PreferencesModelDirectory
    ) -> Task<Void, Never> {
        Task {
            #if DEBUG
                if configuration.inMemory, configuration.seedsConversations { try? await ChatSeed.seed(stack) }
            #endif
            await prepareStorage(stack: stack, preferences: preferences, models: models)
        }
    }

    /// Deletes attachment files that no saved message references and copies left by unfinished drops, and saves
    /// the default model into conversations that have messages and no model, once.
    ///
    /// It runs before any draft exists, so it can't delete an attachment the user is about to send.
    private static func prepareStorage(
        stack: PersistenceStack, preferences: UserPreferences, models: PreferencesModelDirectory
    ) async {
        DroppedFiles.sweep()
        try? await stack.sweepAttachments()
        guard !preferences.conversationModelsSaved else { return }
        let choice = await models.defaultChoice()
        if (try? await stack.conversations.saveModelInConversationsWithoutOne(choice)) != nil {
            preferences.conversationModelsSaved = true
        }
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
        if configuration.inMemory {
            let files = FileAttachmentStore(
                directory: FileManager.default.temporaryDirectory.appending(
                    path: "ibuddy-attachments-\(UUID().uuidString)"))
            return try PersistenceStack(storeURL: nil, attachments: files)
        }
        if let id = configuration.appGroupID, let shared = try? PersistenceStack.appGroup(identifier: id) {
            return shared
        }
        // Without the App Group (an unsigned build, for example) the app keeps its own store.
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return try PersistenceStack(
            storeURL: support.appending(path: "IBuddy.store"),
            attachments: FileAttachmentStore(directory: support.appending(path: "Attachments")))
    }

    /// The ChatGPT account: what the UI controls, and the real account, which the UI tests' scripted one isn't.
    ///
    /// Its tokens live in the Keychain, under a name plugins can't reach.
    private static func makeChatGPT(
        _ configuration: Configuration, preferences: UserPreferences
    ) -> (controls: any ChatGPTAccountControlling, live: ChatGPTAccount?) {
        #if DEBUG
            if configuration.usesMockChatGPT {
                let scripted = PreviewChatGPTAccount(
                    state: .signedIn(email: "person@example.com"), chosen: "gpt-6-luna",
                    welcome: !configuration.mockChatGPTShowsWelcome)
                return (scripted, nil)
            }
        #endif
        let http = URLSessionHTTPClient(
            session: URLSession(configuration: .ephemeral), logSink: SystemLogSink(category: "chatgpt"))
        let account = ChatGPTAccount(
            http: http,
            secrets: KeychainSecretStore(
                keychain: SystemKeychain(), namespace: "openai.chatgpt", servicePrefix: "dev.ibuddy.account"),
            preferences: preferences, logSink: SystemLogSink(category: "chatgpt"),
            makeReceiver: { LoopbackCallbackReceiver() })
        return (account, account)
    }

    /// Chooses the tools offered for each turn.
    ///
    /// The model chooses the plugins it needs, so one router serves every provider, the mock model included.
    private static func makeToolRouter() -> any ToolRouter {
        PluginToolRouter(log: SystemLogSink(category: "routing"))
    }

    private static func makeProviders(
        _ configuration: Configuration, chatGPT account: ChatGPTAccount?
    ) -> [any LLMProvider] {
        #if DEBUG
            if configuration.usesMockProvider {
                // The mock stands in for the on-device model, under its ID, so the title menu lists it as on a device.
                var providers: [any LLMProvider] = [
                    configuration.mockProviderIsUnavailable
                        ? MockProvider(id: .appleOnDevice, availability: .unavailable(.modelNotReady))
                        : configuration.mockProviderSearches
                            ? MockProvider(
                                id: .appleOnDevice, capabilities: .mock(supportsWebSearch: true),
                                responses: [.threeSearches])
                            : MockProvider(
                                id: .appleOnDevice,
                                responses: configuration.usesMockCalendar
                                    ? (configuration.mockCalendarAddsAnEvent
                                        ? CalendarFixture.addResponses() : CalendarFixture.responses())
                                    : configuration.mockProviderAnswersSlowly
                                        ? Array(
                                            repeating: .slowText(fragments: 400, every: .milliseconds(40)), count: 4)
                                        : [])
                ]
                // With the scripted ChatGPT account, a cloud model that can see images answers for it.
                if configuration.usesMockChatGPT {
                    providers.append(
                        MockProvider(
                            id: .chatGPT, displayName: "ChatGPT",
                            capabilities: .mock(isOnDevice: false, contextWindowTokens: 32_000, supportsVision: true)))
                }
                return providers
            }
        #endif
        var providers: [any LLMProvider] = []
        #if canImport(FoundationModels)
            providers.append(
                AppleFoundationModelProvider(
                    factory: SystemLanguageModelFactory(log: SystemLogSink(category: "routing")),
                    availabilitySource: SystemLanguageModelAvailability()))
        #endif
        // ChatGPT comes after the on-device model. Nothing is sent to it before the user has accepted the
        // welcome sheet, so it has no model until then.
        if let account {
            let http = URLSessionHTTPClient(
                session: URLSession(configuration: .ephemeral), logSink: SystemLogSink(category: "chatgpt"))
            providers.append(
                ChatGPTProvider(
                    http: http, tokens: account,
                    model: { account.modelForTurns }, contextWindow: { account.contextWindow(for: $0) },
                    isOffered: { account.isOffered($0) },
                    modelRejected: { slug in await account.refreshModels(rejecting: slug) },
                    allowsWebSearch: { account.allowsWebSearch($0) },
                    webSearchRefused: { account.webSearchRefused($0) }))
        }
        return providers
    }

    /// Runs the ChatGPT launch check, which signs out a session left by an earlier install, and reads the model list
    /// again for a signed-in account.
    func prepareChatGPT() async {
        await liveChatGPT?.prepareForLaunch()
    }

    private static func makeCatalog(
        _ configuration: Configuration, permissions systemPermissions: SystemPermissionsBroker,
        preferences: UserPreferences
    ) -> PluginCatalog {
        let (appGroupID, inMemory) = (configuration.appGroupID, configuration.inMemory)
        var pluginPermissions = systemPermissions
        var registrations = [PluginRegistration(RemindersPlugin.self), PluginRegistration(CalendarPlugin.self)]
        #if DEBUG
            if configuration.usesMockCalendar {
                // The UI tests' calendar is fake and already allowed, so no system prompt gets in the way.
                pluginPermissions = SystemPermissionsBroker(adapter: CalendarFixture.GrantedAdapter())
                registrations = [
                    PluginRegistration(RemindersPlugin.self),
                    CalendarPlugin.registration(store: CalendarFixture.store()),
                ]
            }
        #endif
        let http = URLSessionHTTPClient(
            session: URLSession(configuration: .ephemeral), logSink: SystemLogSink(category: "http"))
        let base = pluginStorageDirectory(appGroupID: appGroupID, inMemory: inMemory)
        let keychain = SystemKeychain()
        let permissions = pluginPermissions
        return PluginCatalog(
            registrations: registrations, isEnabled: { preferences.isPluginEnabled($0) },
            log: SystemLogSink(category: "plugins"),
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
