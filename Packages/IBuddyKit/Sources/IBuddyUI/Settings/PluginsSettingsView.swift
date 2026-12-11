internal import IBuddyAgent
internal import IBuddyDesignSystem
internal import IBuddyPluginSDK
public import SwiftUI

/// Settings → Plugins: turn plugins on and off, see what is wrong with one, and manage what it may do.
public struct PluginsSettingsView: View {
    private let model: PluginsSettingsModel
    private let openSystemSettings: () -> Void

    /// Creates the view.
    public init(model: PluginsSettingsModel, openSystemSettings: @escaping () -> Void) {
        self.model = model
        self.openSystemSettings = openSystemSettings
    }

    public var body: some View {
        List(model.rows) { row in
            NavigationLink {
                PluginDetailView(row: row, model: model, openSystemSettings: openSystemSettings)
            } label: {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(row.name).font(.body)
                    Text(row.summary).font(.subheadline).foregroundStyle(.secondary)
                    if let explanation = Self.explanation(of: row.status) {
                        Text(explanation).font(.caption).foregroundStyle(.orange)
                    }
                }
            }
        }
        .navigationTitle(Text("settings.plugins", bundle: .module))
        .task { await model.refresh() }
    }

    /// Why a plugin isn't fully working, in words the user can read. `nil` when it is.
    static func explanation(of status: PluginRow.Status) -> String? {
        switch status {
        case .active: nil
        case .disabled: String(localized: "plugin.status.disabled", bundle: .module)
        case .incompatible(let version):
            String(localized: "plugin.status.incompatible \(version.description)", bundle: .module)
        case .degraded(let reasons): reasons.map(text(of:)).joined(separator: " ")
        }
    }

    private static func text(of reason: DegradedReason) -> String {
        switch reason {
        case .missingService(let key): String(localized: "plugin.degraded.missing \(key.name)", bundle: .module)
        case .providerDisabled(let key, let provider):
            String(localized: "plugin.degraded.providerDisabled \(key.name) \(provider)", bundle: .module)
        case .dependencyCycle: String(localized: "plugin.degraded.cycle", bundle: .module)
        }
    }
}

/// One plugin: whether it is on, which permissions it has, and which tools run without asking.
struct PluginDetailView: View {
    let row: PluginRow
    let model: PluginsSettingsModel
    let openSystemSettings: () -> Void

    var body: some View {
        Form {
            Section {
                Toggle(
                    String(localized: "plugin.enabled", bundle: .module),
                    isOn: Binding(
                        get: { row.isEnabled },
                        set: { enabled in Task { await model.setEnabled(enabled, for: row.id) } })
                )
                .disabled(!row.canToggle)
                if let explanation = PluginsSettingsView.explanation(of: row.status) {
                    Text(explanation).font(.callout).foregroundStyle(.secondary)
                }
            } footer: {
                Text(row.summary)
            }
            if !row.permissions.isEmpty {
                Section {
                    ForEach(row.permissions) { permission in
                        IBListRow(
                            title: permission.permission.displayName,
                            trailing: Self.text(of: permission.status))
                    }
                    Button(String(localized: "action.openSettings", bundle: .module), action: openSystemSettings)
                } header: {
                    Text("plugin.permissions", bundle: .module)
                }
            }
            if !row.alwaysAllowed.isEmpty {
                Section {
                    ForEach(row.alwaysAllowed) { allowed in
                        HStack {
                            Text(allowed.tool.toolName)
                            Spacer()
                            Button(String(localized: "plugin.revoke", bundle: .module), role: .destructive) {
                                Task { await model.revokeAlwaysAllow(allowed.tool) }
                            }
                        }
                    }
                } header: {
                    Text("plugin.alwaysAllowed", bundle: .module)
                }
            }
        }
        .navigationTitle(row.name)
    }

    private static func text(of status: PermissionStatus) -> String {
        switch status {
        case .granted: String(localized: "permission.granted", bundle: .module)
        case .denied: String(localized: "permission.denied", bundle: .module)
        case .restricted: String(localized: "permission.restricted", bundle: .module)
        case .notDetermined: String(localized: "permission.notDetermined", bundle: .module)
        }
    }
}
