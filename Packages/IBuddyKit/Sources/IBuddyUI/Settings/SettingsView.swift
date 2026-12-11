internal import IBuddyCore
internal import IBuddyDesignSystem
internal import IBuddyPluginSDK
public import SwiftUI

/// Settings: providers, plugins, preferences and memory.
public struct SettingsView: View {
    private let providers: ProvidersSettingsModel
    private let plugins: PluginsSettingsModel
    private let memory: MemorySettingsModel
    private let openSystemSettings: () -> Void

    /// Creates the view.
    ///
    /// - Parameters:
    ///   - providers: Which models are available and how they are chosen.
    ///   - plugins: The plugins and their permissions.
    ///   - memory: What the user told IBuddy about themselves.
    ///   - openSystemSettings: Opens the system's Settings app, for permissions the user denied.
    public init(
        providers: ProvidersSettingsModel, plugins: PluginsSettingsModel, memory: MemorySettingsModel,
        openSystemSettings: @escaping () -> Void
    ) {
        self.providers = providers
        self.plugins = plugins
        self.memory = memory
        self.openSystemSettings = openSystemSettings
    }

    public var body: some View {
        List {
            NavigationLink {
                ProvidersSettingsView(model: providers)
            } label: {
                Label(String(localized: "settings.providers", bundle: .module), systemImage: "cpu")
            }
            NavigationLink {
                PluginsSettingsView(model: plugins, openSystemSettings: openSystemSettings)
            } label: {
                Label(String(localized: "settings.plugins", bundle: .module), systemImage: "puzzlepiece.extension")
            }
            NavigationLink {
                PreferencesSettingsView(model: providers)
            } label: {
                Label(String(localized: "settings.preferences", bundle: .module), systemImage: "slider.horizontal.3")
            }
            NavigationLink {
                MemorySettingsView(model: memory)
            } label: {
                Label(String(localized: "settings.memory", bundle: .module), systemImage: "person.text.rectangle")
            }
        }
        .navigationTitle(Text("settings.title", bundle: .module))
    }
}

/// Settings → Providers: which models are available, and how one is chosen.
public struct ProvidersSettingsView: View {
    @Bindable private var model: ProvidersSettingsModel

    /// Creates the view.
    public init(model: ProvidersSettingsModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                ForEach(model.rows) { row in
                    IBListRow(
                        title: row.name,
                        subtitle: row.unavailableReason
                            ?? String(
                                localized: row.isOnDevice ? "provider.onDevice" : "provider.cloud", bundle: .module),
                        trailing: String(
                            localized: row.isAvailable ? "provider.available" : "provider.unavailable", bundle: .module),
                        systemImage: row.isOnDevice ? "iphone" : "cloud")
                }
            } header: {
                Text("settings.providers.models", bundle: .module)
            }
            Section {
                Picker(String(localized: "settings.routing", bundle: .module), selection: $model.routingMode) {
                    ForEach(RoutingMode.allCases, id: \.self) { mode in
                        Text(Self.name(of: mode)).tag(mode)
                    }
                }
                .pickerStyle(.inline)
            } header: {
                Text("settings.routing", bundle: .module)
            } footer: {
                Text("settings.routing.footer", bundle: .module)
            }
        }
        .navigationTitle(Text("settings.providers", bundle: .module))
        .task { await model.refresh() }
    }

    static func name(of mode: RoutingMode) -> String {
        switch mode {
        case .fallbackChain: String(localized: "routing.fallbackChain", bundle: .module)
        case .userDefault: String(localized: "routing.userDefault", bundle: .module)
        case .onDeviceOnly: String(localized: "routing.onDeviceOnly", bundle: .module)
        }
    }
}

/// Settings → Preferences: which provider to prefer.
public struct PreferencesSettingsView: View {
    @Bindable private var model: ProvidersSettingsModel

    /// Creates the view.
    public init(model: ProvidersSettingsModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Picker(String(localized: "settings.defaultProvider", bundle: .module), selection: $model.defaultProviderID)
            {
                Text("settings.defaultProvider.automatic", bundle: .module).tag(ProviderID?.none)
                ForEach(model.rows) { row in
                    Text(row.name).tag(ProviderID?.some(row.id))
                }
            }
            .pickerStyle(.inline)
        }
        .navigationTitle(Text("settings.preferences", bundle: .module))
        .task { await model.refresh() }
    }
}

/// Settings → Memory: what the user told IBuddy about themselves.
public struct MemorySettingsView: View {
    @Bindable private var model: MemorySettingsModel

    /// Creates the view.
    public init(model: MemorySettingsModel) {
        self.model = model
    }

    public var body: some View {
        Form {
            Section {
                TextField(String(localized: "memory.name", bundle: .module), text: $model.name)
                    .textContentType(.name)
                    .accessibilityIdentifier("memory.name")
                TextField(String(localized: "memory.homeCity", bundle: .module), text: $model.homeCity)
                    .accessibilityIdentifier("memory.homeCity")
            } footer: {
                Text("memory.footer", bundle: .module)
            }
            Section {
                Toggle(String(localized: "memory.cloudConsent", bundle: .module), isOn: $model.allowsCloud)
            } footer: {
                Text("memory.cloudConsent.footer", bundle: .module)
            }
        }
        .navigationTitle(Text("settings.memory", bundle: .module))
    }
}
