internal import IBuddyCore
internal import IBuddyDesignSystem
internal import IBuddyPluginSDK
public import SwiftUI

/// Settings: providers, plugins, preferences and memory.
public struct SettingsView: View {
    private let providers: ProvidersSettingsModel
    private let chatGPT: ChatGPTSettingsModel?
    private let plugins: PluginsSettingsModel
    private let memory: MemorySettingsModel
    private let sources: SourcesModel?
    private let openSystemSettings: () -> Void

    /// Creates the view.
    ///
    /// - Parameters:
    ///   - providers: Which models are available and how they are chosen.
    ///   - chatGPT: Signing in to ChatGPT, or `nil` for an app without it.
    ///   - plugins: The plugins and their permissions.
    ///   - memory: What the user told IBuddy about themselves.
    ///   - sources: Connected sources such as a notes vault, or `nil` for an app without them.
    ///   - openSystemSettings: Opens the system's Settings app, for permissions the user denied.
    public init(
        providers: ProvidersSettingsModel, chatGPT: ChatGPTSettingsModel? = nil, plugins: PluginsSettingsModel,
        memory: MemorySettingsModel, sources: SourcesModel? = nil, openSystemSettings: @escaping () -> Void
    ) {
        self.sources = sources
        self.providers = providers
        self.chatGPT = chatGPT
        self.plugins = plugins
        self.memory = memory
        self.openSystemSettings = openSystemSettings
    }

    public var body: some View {
        List {
            NavigationLink {
                ProvidersSettingsView(model: providers, chatGPT: chatGPT)
            } label: {
                Label(String(localized: "settings.providers", bundle: .module), systemImage: "cpu")
            }
            NavigationLink {
                PluginsSettingsView(model: plugins, openSystemSettings: openSystemSettings)
            } label: {
                Label(String(localized: "settings.plugins", bundle: .module), systemImage: "puzzlepiece.extension")
            }
            if let sources {
                NavigationLink {
                    SourcesView(model: sources)
                } label: {
                    Label(String(localized: "settings.sources", bundle: .module), systemImage: "books.vertical")
                }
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
    private let chatGPT: ChatGPTSettingsModel?

    /// Creates the view.
    public init(model: ProvidersSettingsModel, chatGPT: ChatGPTSettingsModel? = nil) {
        self.model = model
        self.chatGPT = chatGPT
    }

    public var body: some View {
        Form {
            if let chatGPT { ChatGPTSettingsSection(model: chatGPT) }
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
        .task {
            await chatGPT?.load()
            await model.refresh()
        }
        .task { await chatGPT?.observe() }
        .onChange(of: chatGPT?.session) { Task { await model.refresh() } }
        .sheet(isPresented: Binding(get: { chatGPT?.showsWelcome ?? false }, set: { chatGPT?.showsWelcome = $0 })) {
            if let chatGPT {
                ChatGPTWelcomeSheet(
                    onManageUsage: { Task { await chatGPT.manageUsage() } },
                    onContinue: { Task { await chatGPT.continueFromWelcome() } })
            }
        }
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
                ForEach(model.defaultChoices) { choice in
                    Text(choice.note.map { "\(choice.name) (\($0))" } ?? choice.name).tag(ProviderID?.some(choice.id))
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
