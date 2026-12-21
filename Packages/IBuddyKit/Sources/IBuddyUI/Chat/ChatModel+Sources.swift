public import Foundation
internal import IBuddyAgent
internal import IBuddyCore
internal import IBuddyDesignSystem
public import IBuddyPluginSDK
internal import IBuddyServices
internal import Observation
internal import SwiftUI

// The notes, files and pages an answer cites, and opening them.

extension ChatModel {
    /// Opens the Sources sheet for the turn of the answer `id`.
    public func showSources(for id: UUID) {
        guard let sources = answers[id]?.sources, !sources.isEmpty else { return }
        shownSourcesAnswer = id
        shownSources = sources
    }

    /// The notes and files that the turn of answer `id` cited, by id.
    ///
    /// A link in the answer may open only these.
    func sourceLedger(for id: UUID) -> IBSourceLedger {
        var titles: [String: String] = [:]
        var paths: [String: String] = [:]
        var files: Set<String> = []
        for item in answers[id]?.sources ?? [] {
            if let sourceID = item.sourceID { titles[sourceID] = item.title }
        }
        // A document the turn cited is also named by its path, so a link written with the path is its chip.
        for citation in turnNoteSources(containing: id) {
            titles[citation.id] = titles[citation.id] ?? citation.title
            paths[SourcePath.normalized(citation.documentID)] = citation.id
            if citation.kind == .file { files.insert(citation.id) }
        }
        return IBSourceLedger(titles: titles, paths: paths, fileIDs: files, normalize: SourcePath.normalized)
    }

    /// The notes and files cited in the turn that holds the item `id`: from the user's message before it to the next.
    private func turnNoteSources(containing id: UUID) -> [NoteCitation] {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return [] }
        let range = turnRange(around: index)
        let isLastTurn = range.upperBound == items.count
        return items[range].flatMap(\.noteSources) + (isLastTurn ? pendingNoteCitations : [])
    }

    /// The items of the turn that holds the item at `index`: a user message and everything after it up to the next.
    func turnRange(around index: Int) -> Range<Int> {
        var start = index
        while start > 0, !items[start].isUser { start -= 1 }
        var end = index + 1
        while end < items.count, !items[end].isUser { end += 1 }
        return start..<end
    }

    /// Opens a note or a file a link or a card in the conversation points to, if the item's turn cited it.
    ///
    /// - Parameters:
    ///   - sourceID: The id the link or card carries.
    ///   - item: The answer or card it is in. Without it, the latest turn.
    public func openSource(_ sourceID: String, from item: UUID? = nil) {
        guard let citation = citation(for: sourceID, from: item) else { return }
        openedSource = citation
    }

    /// The note or file the turn of `item` cited under `sourceID`, if it did.
    ///
    /// An id is issued for one turn, so another turn's list never answers for it.
    public func citation(for sourceID: String, from item: UUID? = nil) -> NoteCitation? {
        guard let id = item ?? items.last?.id else { return nil }
        return turnNoteSources(containing: id).first(where: { $0.id == sourceID })
    }

    /// Closes the note or file the user opened.
    public func closeOpenedSource() { openedSource = nil }

    /// Closes the Sources sheet.
    public func dismissSources() {
        shownSources = nil
    }
}
