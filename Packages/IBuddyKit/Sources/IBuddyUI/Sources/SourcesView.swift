internal import IBuddyDesignSystem
internal import IBuddyPluginSDK
public import SwiftUI

/// Settings › Sources: connect a vault, see how it is indexed, choose who may read it, and download the search
/// model.
public struct SourcesView: View {
    @Bindable private var model: SourcesModel

    public init(model: SourcesModel) { self.model = model }

    public var body: some View {
        List {
            ForEach(model.groups) { group in groupSection(group) }
            if let row = model.modelRow {
                Section {
                    SourceStatusRow(row.content)
                    if let action = row.action {
                        Button(SourcesCopy.title(of: action)) { model.performOnModel(action) }
                            .frame(minHeight: 44, alignment: .leading)
                    }
                } header: {
                    Text("sources.model.header", bundle: .module)
                } footer: {
                    // The model's licence asks for this notice (Apache 2.0).
                    Text("sources.model.notice", bundle: .module)
                }
            }
        }
        .navigationTitle(Text("sources.title", bundle: .module))
        .task { await model.observe() }
        .fileImporter(
            isPresented: $model.isPickingFolder,
            allowedContentTypes: [.folder]
        ) { result in
            if case .success(let url) = result { Task { await model.connect(folder: url) } }
        }
        .alert(item: Binding(get: { model.alert }, set: { model.alert = $0 })) { alert in
            Self.alert(alert, answer: model.answer)
        }
        .confirmationDialog(
            Self.confirmationTitle(
                model.confirmation, name: model.confirmation.map { model.name(ofSource: $0.sourceID) } ?? ""),
            isPresented: Binding(get: { model.confirmation != nil }, set: { if !$0 { model.cancelConfirmation() } }),
            titleVisibility: .visible, presenting: model.confirmation
        ) { confirmation in
            Button(
                Self.confirmationButton(confirmation), role: Self.isDisconnect(confirmation) ? .destructive : nil
            ) { model.confirm(confirmation) }
        } message: { confirmation in
            Text(Self.confirmationMessage(confirmation))
        }
        .sheet(item: Binding(get: { model.showingUnreadable }, set: { model.showingUnreadable = $0 })) { status in
            UnreadableFilesSheet(status: status) { model.showingUnreadable = nil }
        }
    }

    // MARK: Sections

    @ViewBuilder
    private func groupSection(_ group: SourcesModel.Group) -> some View {
        Section {
            if group.sources.isEmpty {
                EmptyState(
                    title: String(localized: "sources.empty.title", bundle: .module), message: group.connector.hint,
                    systemImage: "folder.badge.plus")
                if model.isConnecting {
                    connectingRow
                } else {
                    Button(group.connector.title) { model.chooseFolder(for: group.connector.pluginID) }
                        .frame(minHeight: 44, alignment: .leading)
                        .accessibilityIdentifier("sources.choose")
                }
            }
            ForEach(group.sources) { status in sourceRows(status) }
            if let error = model.connectionError, model.errorPluginID == group.connector.pluginID {
                errorRows(error)
            }
            if model.isConnecting, !group.sources.isEmpty { connectingRow }
        } header: {
            Text(group.connector.displayName)
        }
    }

    /// A row that says a folder is being connected, with the system's spinner.
    ///
    /// Choose isn't offered meanwhile.
    private var connectingRow: some View {
        HStack(spacing: Spacing.s) {
            ProgressView()
            Text("sources.connecting", bundle: .module).foregroundStyle(.secondary)
        }
        .frame(minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sources.connecting")
    }

    /// What went wrong, in the plugin's section next to Choose: the text in the primary color, and only the symbol in
    /// the warning color.
    @ViewBuilder
    private func errorRows(_ error: String) -> some View {
        Label {
            Text(error)
        } icon: {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(IBColor.warning)
        }
        .accessibilityIdentifier("sources.error")
        ForEach(model.choices, id: \.self) { vault in
            Button(vault) { Task { await model.choose(vault) } }
                .frame(minHeight: 44, alignment: .leading)
                .disabled(model.isConnecting)
        }
        if model.choices.isEmpty, model.lastAttempt != nil {
            Button(SourcesCopy.title(of: .chooseAgain)) { model.chooseAgain() }
                .frame(minHeight: 44, alignment: .leading)
                .disabled(model.isConnecting)
                .accessibilityIdentifier("sources.chooseAgain")
        }
    }

    @ViewBuilder
    private func sourceRows(_ status: SourceStatus) -> some View {
        SourceStatusRow(SourcesCopy.content(for: status))
        if let action = SourcesCopy.action(for: status) {
            Button(SourcesCopy.title(of: action)) {
                if action == .reindex {
                    model.confirmation = .reindex(sourceID: status.id)
                } else {
                    model.perform(action, on: status)
                }
            }
            .frame(minHeight: 44, alignment: .leading)
            .disabled(model.isConnecting)
        }
        ForEach(Array(SourcesCopy.notes(for: status).enumerated()), id: \.offset) { _, line in
            SourceStatusRow(SourceStatusContent(name: status.name, status: line.text, isProblem: line.isProblem))
            if let action = line.action {
                Button(SourcesCopy.title(of: action)) { model.perform(action, on: status) }
                    .frame(minHeight: 44, alignment: .leading)
            }
        }
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Toggle(
                String(localized: "sources.cloud.title", bundle: .module),
                isOn: Binding(get: { status.cloudAllowed }, set: { model.setCloudAllowed($0, for: status) }))
            Text("sources.cloud.footer", bundle: .module).font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("sources.cloud")
        Button(String(localized: "sources.action.disconnect", bundle: .module), role: .destructive) {
            model.confirmation = .disconnect(sourceID: status.id)
        }
        .frame(minHeight: 44, alignment: .leading)
    }

    // MARK: Alerts and dialogs

    static func alert(
        _ alert: SourcesModel.Alert, answer: @escaping (SourcesModel.Alert, Bool) -> Void
    ) -> SwiftUI.Alert {
        switch alert {
        case .downloadModel(let megabytes):
            SwiftUI.Alert(
                title: Text("sources.alert.download.title", bundle: .module),
                message: Text(
                    String(format: String(localized: "sources.alert.download.message %lld", bundle: .module), megabytes)
                ),
                primaryButton: .default(Text("sources.alert.download.accept", bundle: .module)) { answer(alert, true) },
                secondaryButton: .cancel(Text("sources.alert.download.decline", bundle: .module)) {
                    answer(alert, false)
                })
        case .useCellular(let megabytes):
            SwiftUI.Alert(
                title: Text(
                    String(format: String(localized: "sources.alert.cellular.title %lld", bundle: .module), megabytes)),
                primaryButton: .default(Text("sources.alert.cellular.accept", bundle: .module)) { answer(alert, true) },
                secondaryButton: .cancel(Text("sources.alert.cellular.decline", bundle: .module)) {
                    answer(alert, false)
                })
        }
    }

    static func isDisconnect(_ confirmation: SourcesModel.Confirmation) -> Bool {
        if case .disconnect = confirmation { true } else { false }
    }

    /// "Disconnect Personal?" and "Reindex Personal?": the question names the vault.
    static func confirmationTitle(_ confirmation: SourcesModel.Confirmation?, name: String) -> String {
        switch confirmation {
        case .reindex?: String(format: String(localized: "sources.confirm.reindex.title %@", bundle: .module), name)
        case .disconnect?:
            String(format: String(localized: "sources.confirm.disconnect.title %@", bundle: .module), name)
        case nil: ""
        }
    }

    static func confirmationMessage(_ confirmation: SourcesModel.Confirmation) -> String {
        switch confirmation {
        case .reindex: String(localized: "sources.confirm.reindex.message", bundle: .module)
        case .disconnect: String(localized: "sources.confirm.disconnect.message", bundle: .module)
        }
    }

    static func confirmationButton(_ confirmation: SourcesModel.Confirmation) -> String {
        switch confirmation {
        case .reindex: String(localized: "sources.action.reindex", bundle: .module)
        case .disconnect: String(localized: "sources.action.disconnect", bundle: .module)
        }
    }
}

/// The files of a source that couldn't be read, each with why.
struct UnreadableFilesSheet: View {
    let status: SourceStatus
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            List(status.unreadable, id: \.documentID) { file in
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(file.documentID).font(.body)
                    Text(file.reason).font(.subheadline).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            .navigationTitle(Text("sources.unreadable.title", bundle: .module))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close, action: onClose) } }
        }
        .presentationDetents([.medium, .large])
    }
}
