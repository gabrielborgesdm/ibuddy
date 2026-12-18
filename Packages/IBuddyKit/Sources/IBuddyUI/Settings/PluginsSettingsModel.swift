public import IBuddyAgent
public import IBuddyCore
public import IBuddyPluginSDK
public import IBuddyServices
public import Observation

/// One plugin as Settings → Plugins shows it.
public struct PluginRow: Identifiable, Sendable, Hashable {
    /// Where the plugin stands, in words Settings can show.
    public enum Status: Sendable, Hashable {
        /// Loaded and working.
        case active
        /// Loaded, but some features need something that isn't available.
        case degraded([DegradedReason])
        /// Turned off by the user.
        case disabled
        /// Built for an SDK version this app doesn't accept, so it isn't loaded.
        case incompatible(targets: SemanticVersion)
    }

    /// A system permission the plugin uses, and where it stands.
    public struct Permission: Identifiable, Sendable, Hashable {
        public let permission: SystemPermission
        public let status: PermissionStatus
        public var id: SystemPermission { permission }
    }

    /// A tool the user chose to always allow.
    public struct AlwaysAllowed: Identifiable, Sendable, Hashable {
        public let tool: ToolID
        public var id: ToolID { tool }
    }

    public let id: String
    public let name: String
    public let summary: String
    public let isEnabled: Bool
    public let status: Status
    public let permissions: [Permission]
    public let alwaysAllowed: [AlwaysAllowed]

    /// Whether the user can turn the plugin on or off.
    ///
    /// An incompatible plugin can't be turned on.
    public var canToggle: Bool {
        if case .incompatible = status { false } else { true }
    }
}

/// The rows of Settings → Plugins, built from the catalog.
@Observable @MainActor
public final class PluginsSettingsModel {
    /// The plugins, in registration order.
    public private(set) var rows: [PluginRow] = []

    private let catalog: PluginCatalog
    private let preferences: UserPreferences
    private let permissions: any PermissionsBroker

    /// Creates the model.
    public init(catalog: PluginCatalog, preferences: UserPreferences, permissions: any PermissionsBroker) {
        self.catalog = catalog
        self.preferences = preferences
        self.permissions = permissions
    }

    /// Reads the catalog, the preferences and the permission statuses again.
    public func refresh() async {
        var rows: [PluginRow] = []
        let alwaysAllowed = preferences.alwaysAllowedTools
        for entry in catalog.entries {
            let id = entry.manifest.id
            var permissionRows: [PluginRow.Permission] = []
            for permission in entry.manifest.permissions {
                permissionRows.append(
                    PluginRow.Permission(permission: permission, status: await permissions.status(of: permission)))
            }
            rows.append(
                PluginRow(
                    id: id, name: entry.manifest.name, summary: entry.manifest.summary,
                    isEnabled: preferences.isPluginEnabled(id), status: Self.status(of: entry.state),
                    permissions: permissionRows,
                    alwaysAllowed: alwaysAllowed.filter { $0.pluginID == id }
                        .sorted { $0.rawValue < $1.rawValue }.map(PluginRow.AlwaysAllowed.init(tool:))))
        }
        self.rows = rows
    }

    /// Turns a plugin on or off.
    ///
    /// Its data and secrets stay either way.
    public func setEnabled(_ enabled: Bool, for pluginID: String) async {
        preferences.setPluginEnabled(enabled, pluginID: pluginID)
        await refresh()
    }

    /// Stops always allowing `tool`, so it asks again.
    public func revokeAlwaysAllow(_ tool: ToolID) async {
        preferences.setAlwaysAllowed(false, for: tool)
        await refresh()
    }

    private static func status(of state: PluginState) -> PluginRow.Status {
        switch state {
        case .active: .active
        case .degraded(let reasons): .degraded(reasons)
        case .disabled: .disabled
        case .incompatible(let targets): .incompatible(targets: targets)
        }
    }
}
