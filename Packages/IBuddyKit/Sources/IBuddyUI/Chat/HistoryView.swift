internal import IBuddyDesignSystem
public import IBuddyServices
public import SwiftUI

/// Past conversations, with rename and delete.
public struct HistoryView: View {
    private let model: HistoryModel
    private let onSelect: (Conversation) -> Void
    @State private var renaming: Conversation?
    @State private var newTitle = ""

    /// Creates the view.
    ///
    /// - Parameters:
    ///   - model: The conversations.
    ///   - onSelect: Called when the user opens one.
    public init(model: HistoryModel, onSelect: @escaping (Conversation) -> Void) {
        self.model = model
        self.onSelect = onSelect
    }

    public var body: some View {
        List {
            ForEach(model.conversations) { conversation in
                Button {
                    onSelect(conversation)
                } label: {
                    IBListRow(
                        title: conversation.title ?? String(localized: "history.untitled", bundle: .module),
                        trailing: conversation.updatedAt.formatted(date: .abbreviated, time: .omitted)
                    )
                    // A plain button only takes taps on what it draws, so the whole row is made its shape.
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button(role: .destructive) {
                        Task { await model.delete(conversation.id) }
                    } label: {
                        Label(String(localized: "history.delete", bundle: .module), systemImage: "trash")
                    }
                    Button {
                        newTitle = conversation.title ?? ""
                        renaming = conversation
                    } label: {
                        Label(String(localized: "history.rename", bundle: .module), systemImage: "pencil")
                    }
                }
            }
        }
        .overlay {
            if model.conversations.isEmpty {
                EmptyState(
                    title: String(localized: "history.empty.title", bundle: .module),
                    message: String(localized: "history.empty.message", bundle: .module),
                    systemImage: "clock")
            }
        }
        .navigationTitle(Text("history.title", bundle: .module))
        .task { await model.load() }
        .alert(String(localized: "history.rename", bundle: .module), isPresented: renamingBinding) {
            TextField(String(localized: "history.rename.field", bundle: .module), text: $newTitle)
            Button(String(localized: "history.rename.save", bundle: .module)) {
                if let renaming { Task { await model.rename(renaming.id, to: newTitle) } }
            }
            Button(String(localized: "history.rename.cancel", bundle: .module), role: .cancel) {}
        }
    }

    private var renamingBinding: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }
}
