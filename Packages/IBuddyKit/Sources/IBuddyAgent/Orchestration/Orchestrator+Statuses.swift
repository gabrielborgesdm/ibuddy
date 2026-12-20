public import IBuddyCore
internal import IBuddyPluginSDK
internal import IBuddyServices

/// What each provider can do right now, for Settings, the composer and the title menu.
extension Orchestrator {
    /// Whether each provider can serve requests right now, for Settings.
    public func providerStatuses() async -> [ProviderStatus] {
        await statuses()
    }

    /// Every provider's status for the models `models` names, for the composer and the title menu.
    ///
    /// - Parameter models: The model to ask a provider for, by provider.
    /// - Returns: Each provider's status.
    public func providerStatuses(models: [ProviderID: String]) async -> [ProviderStatus] {
        await statuses(models: models)
    }

    /// Every provider's status, for the model each request names.
    ///
    /// - Parameter models: The model to ask a provider for, by provider. A provider that isn't listed is
    ///   described by its own default model.
    /// - Returns: Each provider's status.
    func statuses(models: [ProviderID: String] = [:]) async -> [ProviderStatus] {
        // The tools are only needed to size the images a vision model takes, so they are read on first use.
        var catalogTools: [CatalogTool]?
        var result: [ProviderStatus] = []
        for provider in providers {
            let capabilities = provider.capabilities(forModel: models[provider.id])
            var maxImages: Int?
            if capabilities.supportsVision {
                if catalogTools == nil { catalogTools = await catalog.tools() }
                let tools = (capabilities.supportsToolCalling ? catalogTools : nil) ?? []
                // A message with images is untrusted, so its turn's system message always carries the notice.
                let system =
                    await context.systemMessage(
                        for: ToolContext(), destination: capabilities.isOnDevice ? .onDevice : .cloud)
                    + "\n\n" + UntrustedContentWrapper.systemNotice
                let counted = ToolGroupBudget(
                    definitions: tools.map {
                        ToolDefinition(
                            name: $0.modelName, description: $0.tool.description, parameters: $0.tool.parameters)
                    },
                    groups: capabilities.supportsToolGroups ? ToolGroup.groups(of: tools) : [],
                    capabilities: capabilities, offerLimit: capabilities.maxTools)
                let fixed = counted.worstCaseFixedTokens(system: system, estimator: provider.tokenEstimator)
                maxImages = ImageCapacity.maxImages(
                    window: capabilities.contextWindowTokens, fixed: fixed, tokensPerImage: capabilities.tokensPerImage)
            }
            result.append(
                ProviderStatus(
                    id: provider.id, displayName: provider.displayName, isOnDevice: capabilities.isOnDevice,
                    availability: await provider.availability(), supportsVision: capabilities.supportsVision,
                    maxImagesPerMessage: maxImages, contextWindow: capabilities.contextWindowTokens))
        }
        return result
    }
}
