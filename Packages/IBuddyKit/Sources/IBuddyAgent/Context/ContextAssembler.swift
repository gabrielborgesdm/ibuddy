internal import Foundation
public import IBuddyPluginSDK
public import IBuddyServices

/// Where a request is going, which decides what may go in it.
public enum ContextDestination: Sendable, Hashable {
    /// The model runs on this device. Nothing leaves it.
    case onDevice
    /// The model runs on a server.
    case cloud
}

/// Builds the system message every request starts with: who the assistant is, what day and time it is, what
/// the user has told it about themselves, and what enabled plugins add.
public struct ContextAssembler: Sendable {
    /// The heading of the section that lists what the user has told IBuddy about themselves.
    public static let profileHeading = "About the user"

    private let catalog: PluginCatalog
    private let memory: UserMemory?
    private let preferences: UserPreferences?

    /// Creates an assembler.
    ///
    /// - Parameters:
    ///   - catalog: Where plugin context comes from.
    ///   - memory: The profile facts the user has set, if any.
    ///   - preferences: Holds the user's consent to send profile facts to cloud models. Without it, consent
    ///     is the default: allowed.
    public init(catalog: PluginCatalog, memory: UserMemory? = nil, preferences: UserPreferences? = nil) {
        self.catalog = catalog
        self.memory = memory
        self.preferences = preferences
    }

    /// The system message for a request to `destination`.
    public func systemMessage(for context: ToolContext, destination: ContextDestination) async -> String {
        var sections = [Self.introduction, Self.clock(for: context)]
        if let profile = profileSection(for: destination) { sections.append(profile) }
        sections.append(contentsOf: await pluginSections(for: context, destination: destination))
        return sections.joined(separator: "\n\n")
    }

    /// What the plugin context of a request would carry: restricted to the device as soon as one plugin that
    /// adds context is.
    public func policy(for context: ToolContext) async -> EffectivePolicy {
        EffectivePolicy.combine(
            await pluginContexts(for: context).map {
                PolicyInput(source: $0.manifest.id, trust: .trusted, cloudAllowed: $0.manifest.dataPolicy.cloudAllowed)
            })
    }

    // MARK: Sections

    private static let introduction =
        "You are IBuddy, a helpful assistant on the user's iPhone. Answer concisely and in the user's language."

    private static func clock(for context: ToolContext) -> String {
        let posix = Locale(identifier: "en_US_POSIX")
        let timestamp = context.date.formatted(Date.ISO8601FormatStyle(timeZone: context.timeZone))
        let weekday = context.date.formatted(
            Date.FormatStyle(locale: posix, timeZone: context.timeZone).weekday(.wide))
        return """
            Current date and time: \(timestamp) (\(weekday))
            Time zone: \(context.timeZone.identifier)
            Locale: \(context.locale.identifier)
            Resolve relative dates such as "today" and "tomorrow" against this date and time zone.
            """
    }

    private func profileSection(for destination: ContextDestination) -> String? {
        guard let memory else { return nil }
        if destination == .cloud, !(preferences?.memoryCloudConsent ?? true) { return nil }
        let profile = memory.profile
        var lines: [String] = []
        if let name = profile.name { lines.append("- Name: \(name)") }
        if let city = profile.homeCity { lines.append("- Home city: \(city)") }
        guard !lines.isEmpty else { return nil }
        return ([Self.profileHeading + ":"] + lines).joined(separator: "\n")
    }

    /// The context of each plugin that has some, whatever its data policy.
    private func pluginContexts(for context: ToolContext) async -> [(manifest: PluginManifest, text: String)] {
        var contexts: [(manifest: PluginManifest, text: String)] = []
        for entry in catalog.contextProviders() {
            guard let text = await entry.provider.context(for: context), !text.isEmpty else { continue }
            contexts.append((entry.manifest, text))
        }
        return contexts
    }

    /// Plugin context sections.
    ///
    /// Plugins whose data stays on the device add nothing to a cloud request.
    private func pluginSections(for context: ToolContext, destination: ContextDestination) async -> [String] {
        await pluginContexts(for: context)
            .filter { destination == .onDevice || $0.manifest.dataPolicy.cloudAllowed }
            .map { "Context from \($0.manifest.name):\n\($0.text)" }
    }
}
