internal import Foundation
public import IBuddyPluginSDK
public import SwiftUI
internal import Synchronization

/// The state behind a checklist card: its tasks, and what a tap does to the note.
///
/// A tap changes the note at once, through the plugin's own file access: it is the user's own action on their own
/// note, so no model and no confirmation are involved. Only the tapped task's box changes, and only when its line
/// is still in the note.
@MainActor @Observable
final class ChecklistModel {
    private struct Item {
        var id: String
        var text: String
        var isDone: Bool
        var state: ChecklistTask.State
        let line: Int
        let hash: String
    }

    private struct Section {
        var heading: String?
        var items: [Item]
    }

    private let registry: VaultRegistry
    private let title: String
    private let path: String
    private let vaultID: String
    private let vaultName: String
    private let sourceID: String?
    private let moreCount: Int
    private var sections: [Section]
    private var isReadOnly = false
    /// Until the card has looked at the note once, its rows can't be ticked: they may be out of date.
    private var isLoading = true
    private var successCount = 0
    private var failureCount = 0
    private var announcement: ChecklistContent.Announcement?
    private var announced = 0

    init(payload: JSONValue, registry: VaultRegistry) {
        self.registry = registry
        title = payload["title"]?.stringValue ?? ""
        path = payload["path"]?.stringValue ?? ""
        vaultID = payload["vault"]?.stringValue ?? ""
        vaultName = payload["vaultName"]?.stringValue ?? ""
        moreCount = payload["more"]?.numberValue.map { Int($0) } ?? 0
        let prefix = "ibuddy-source://"
        sourceID = payload["link"]?.stringValue.flatMap {
            $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil
        }
        var number = 0
        sections = (payload["lists"]?.arrayValue ?? []).map { list in
            Section(
                heading: list["heading"]?.stringValue,
                items: (list["tasks"]?.arrayValue ?? []).map { task in
                    defer { number += 1 }
                    return Item(
                        id: "t\(number)", text: task["text"]?.stringValue ?? "",
                        isDone: task["done"]?.boolValue == true,
                        state: .idle, line: task["line"]?.numberValue.map { Int($0) } ?? 0,
                        hash: task["hash"]?.stringValue ?? "")
                })
        }
    }

    var content: ChecklistContent {
        ChecklistContent(
            title: title,
            sections: sections.enumerated().map { offset, section in
                ChecklistSection(
                    id: offset, heading: section.heading,
                    tasks: section.items.map {
                        ChecklistTask(id: $0.id, text: $0.text, isDone: $0.isDone, state: $0.state)
                    })
            }, moreCount: moreCount, sourceID: sourceID, isReadOnly: isReadOnly,
            readOnlyFooter: String(
                format: String(localized: "obsidian.checklist.connect %@", bundle: .module), vaultName),
            isLoading: isLoading, successCount: successCount, failureCount: failureCount, announcement: announcement)
    }

    // MARK: Looking at the note

    /// Reads the tasks from the note again, when the card appears: a task ticked in Obsidian shows ticked, and one that
    /// is gone says so.
    ///
    /// A vault that was disconnected makes the card read-only.
    func refresh() async {
        defer { isLoading = false }
        guard let vault = await registry.vault(vaultID) else {
            isReadOnly = true
            return
        }
        isReadOnly = false
        guard let note = await Self.currentNote(path, in: vault) else { return }
        for section in sections.indices {
            for item in sections[section].items.indices {
                var task = sections[section].items[item]
                if case .writing = task.state { continue }
                if let line = ChecklistCards.locate(hash: task.hash, near: task.line, in: note.rawLines),
                    let current = ChecklistCards.parse(note.rawLines[line], index: line)
                {
                    task.isDone = current.isDone
                    if case .missing = task.state { task.state = .idle }
                } else {
                    task.state = .missing(String(localized: "obsidian.checklist.missing", bundle: .module))
                }
                sections[section].items[item] = task
            }
        }
    }

    /// The note as it is now, or `nil` when it can't be read (the card then keeps what it has).
    private static func currentNote(_ path: String, in vault: ObsidianVault) async -> ParsedNote? {
        do {
            return try await vault.note(at: path).note
        } catch FileAccessError.missing {
            // The listing may be old: look again before saying the note is gone.
            guard (try? await vault.scan()) != nil else { return nil }
            return try? await vault.note(at: path).note
        } catch {
            return nil
        }
    }

    // MARK: Tapping

    /// What a write left the task as.
    private struct Toggled {
        let isDone: Bool
    }

    func toggle(_ id: String) async {
        guard !isReadOnly, !isLoading, let place = locate(id) else { return }
        let task = sections[place.section].items[place.item]
        switch task.state {
        case .writing, .missing: return
        case .idle, .message: break
        }
        set(.writing, at: place)
        let outcome = Mutex<Toggled?>(nil)
        do {
            guard let vault = await registry.vault(vaultID) else { throw FileAccessError.notGranted(vaultID) }
            _ = try await vault.scan()
            guard let file = (try await vault.listing()).links.path(matching: path) else {
                throw FileAccessError.missing(path)
            }
            let (hash, line) = (task.hash, task.line)
            try await vault.write(file) { data in
                guard let note = NoteText(data) else { throw WriteTools.Stop.notUTF8 }
                let result = try ChecklistCards.toggled(note.text, hash: hash, near: line)
                outcome.withLock { $0 = Toggled(isDone: result.isDone) }
                return note.encoded(result.text)
            }
            if let now = outcome.withLock({ $0 }) {
                sections[place.section].items[place.item].isDone = now.isDone
            }
            set(.idle, at: place)
            successCount += 1
            try? await registry.knowledge.reindex(sourceID: vaultID, path: file)
        } catch {
            fail(error, at: place)
        }
    }

    private func fail(_ error: any Error, at place: (section: Int, item: Int)) {
        let message: String
        if (error as? WriteTools.Stop) == .changed {
            message = String(localized: "obsidian.checklist.changed", bundle: .module)
        } else {
            message = String(
                format: String(localized: "obsidian.checklist.failed %@", bundle: .module),
                Self.reason(for: error, vault: vaultName))
        }
        set(.message(message), at: place)
        failureCount += 1
        announced += 1
        announcement = ChecklistContent.Announcement(id: announced, text: message)
    }

    private static func reason(for error: any Error, vault: String) -> String {
        switch error {
        case FileAccessError.accessLost, FileAccessError.notGranted:
            String(format: String(localized: "obsidian.checklist.cannotOpen %@", bundle: .module), vault)
        case FileAccessError.inCloud: String(localized: "obsidian.checklist.inCloud", bundle: .module)
        case FileAccessError.missing: String(localized: "obsidian.checklist.missing", bundle: .module)
        default: String(localized: "obsidian.checklist.unknown", bundle: .module)
        }
    }

    private func locate(_ id: String) -> (section: Int, item: Int)? {
        for (section, value) in sections.enumerated() {
            if let item = value.items.firstIndex(where: { $0.id == id }) { return (section, item) }
        }
        return nil
    }

    private func set(_ state: ChecklistTask.State, at place: (section: Int, item: Int)) {
        sections[place.section].items[place.item].state = state
    }
}

/// Draws the checklist card from its attachment.
struct ChecklistCardView: View {
    @State private var model: ChecklistModel

    init(attachment: Attachment, registry: VaultRegistry) {
        _model = State(initialValue: ChecklistModel(payload: attachment.payload, registry: registry))
    }

    var body: some View {
        ChecklistCard(model.content) { id in
            Task { await model.toggle(id) }
        }
        .task { await model.refresh() }
    }
}
