internal import IBuddyCore
internal import IBuddyDesignSystem
public import SwiftUI

/// The rows of the title menu: the on-device model, the ChatGPT models, and a way to Settings.
struct ModelPickerMenu: View {
    let model: ModelPickerModel
    let openProviderSettings: () -> Void

    var body: some View {
        let menu = model.menu
        if let onDevice = menu.onDevice {
            Section(String(localized: "model.section.onDevice", bundle: .module)) { rowButton(onDevice) }
        }
        if !menu.chatGPT.isEmpty {
            Section {
                ForEach(menu.chatGPT) { rowButton($0) }
                if !menu.more.isEmpty {
                    Menu(String(localized: "model.menu.more", bundle: .module)) {
                        ForEach(menu.more) { rowButton($0) }
                    }
                }
            } header: {
                Text("model.section.chatGPT", bundle: .module)
            } footer: {
                if let footer = menu.chatGPTFooter { Text(footer) }
            }
        }
        Button(action: openProviderSettings) {
            Label(String(localized: "model.menu.providerSettings", bundle: .module), systemImage: "gearshape")
        }
    }

    private func rowButton(_ row: ModelPickerModel.Row) -> some View {
        // A toggle is what a menu draws with a checkmark. Its title and mark are the row's title and subtitle, and
        // VoiceOver reads the name, the mark and "selected". Choosing the selected row again changes nothing.
        Toggle(
            isOn: Binding(get: { row.isSelected }, set: { _ in Task { await model.select(row.choice) } })
        ) {
            Text(row.title)
            if let mark = row.markText { Text(mark) }
        }
        // The system draws the menu, so accessibility modifiers here wouldn't reach it.
        .disabled(!row.isEnabled)
    }
}

extension View {
    /// Makes the navigation title the conversation's model menu, with where it runs under it.
    ///
    /// - Parameters:
    ///   - model: The picker, or `nil` to leave the title alone.
    ///   - openProviderSettings: Opens Settings → Providers.
    /// - Returns: The view, with the title menu.
    @ViewBuilder
    public func modelPickerTitle(_ model: ModelPickerModel?, openProviderSettings: @escaping () -> Void) -> some View {
        if let model {
            self
                .navigationTitle(model.title)
                .navigationSubtitle(model.subtitle)
                .toolbarTitleMenu { ModelPickerMenu(model: model, openProviderSettings: openProviderSettings) }
                .task(id: ObjectIdentifier(model)) { await model.follow() }
        } else {
            self
        }
    }
}
