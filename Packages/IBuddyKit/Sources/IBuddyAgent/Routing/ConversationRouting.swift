public import Foundation
public import IBuddyCore
public import IBuddyServices

/// What the composer and the title menu need to know to say what a turn would do.
public struct RoutingSnapshot: Sendable, Hashable {
    /// The routing settings for the conversation: its own model replaces the user's default.
    public var configuration: RoutingConfiguration
    /// Every provider's status, for the conversation's model.
    public var statuses: [ProviderStatus]
    /// The conversation's model: the one saved with it, or the default it would start with.
    public var model: ModelChoice?
    /// The model each provider uses when the conversation names none for it: the one chosen in Settings.
    public var settingsModels: [ProviderID: ModelChoice]
    /// Whether everything in the conversation may be sent to a cloud provider.
    public var cloudAllowed: Bool

    /// Creates a snapshot.
    public init(
        configuration: RoutingConfiguration, statuses: [ProviderStatus], model: ModelChoice?,
        settingsModels: [ProviderID: ModelChoice] = [:], cloudAllowed: Bool = true
    ) {
        self.configuration = configuration
        self.statuses = statuses
        self.model = model
        self.settingsModels = settingsModels
        self.cloudAllowed = cloudAllowed
    }

    /// What a draft with `imageCount` images would do if it were sent now.
    public func preview(imageCount: Int) -> RoutingPreview {
        ModelRoutingPolicy.preview(
            configuration: configuration, providers: statuses, cloudAllowed: cloudAllowed, imageCount: imageCount)
    }
}

/// Reads a conversation's routing, for screens that show what a turn would do.
public protocol ConversationRouting: Sendable {
    /// The routing snapshot of a conversation, as it is now.
    func snapshot(for conversationID: UUID) async -> RoutingSnapshot
}

/// The routing of conversations in the store, over the orchestrator's providers.
public struct StoredConversationRouting: ConversationRouting {
    private let store: ConversationStore
    private let orchestrator: Orchestrator
    private let routing: @Sendable () -> RoutingConfiguration
    private let models: any ModelDirectory

    /// Creates the routing source.
    ///
    /// - Parameters:
    ///   - store: Holds each conversation's saved model.
    ///   - orchestrator: Knows each provider's status.
    ///   - routing: The user's routing settings.
    ///   - models: Names the default model and the Settings models.
    public init(
        store: ConversationStore, orchestrator: Orchestrator, routing: @escaping @Sendable () -> RoutingConfiguration,
        models: any ModelDirectory
    ) {
        self.store = store
        self.orchestrator = orchestrator
        self.routing = routing
        self.models = models
    }

    public func snapshot(for conversationID: UUID) async -> RoutingSnapshot {
        let conversation = try? await store.conversation(conversationID)
        let defaultChoice = await models.defaultChoice()
        let model = conversation?.model ?? defaultChoice
        var configuration = routing()
        configuration.defaultProviderID = ProviderID(model.providerID)
        configuration.staysOnDevice = configuration.staysOnDevice || (conversation?.staysOnDevice ?? false)
        let statuses = await orchestrator.providerStatuses(
            models: model.modelID.map { [ProviderID(model.providerID): $0] } ?? [:])
        var settings: [ProviderID: ModelChoice] = [:]
        for status in statuses { settings[status.id] = await models.settingsChoice(for: status.id) }
        return RoutingSnapshot(
            configuration: configuration, statuses: statuses, model: model, settingsModels: settings,
            cloudAllowed: !(conversation?.staysOnDevice ?? false))
    }
}
