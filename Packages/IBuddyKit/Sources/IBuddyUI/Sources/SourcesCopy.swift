internal import Foundation
internal import IBuddyDesignSystem
internal import IBuddyPluginSDK

/// What a button next to a source's status does.
public enum SourceRowAction: Sendable, Hashable {
    case chooseAgain
    case tryAgain
    case cancel
    case reindex
    case downloadFiles
    case downloadModel
    case showUnreadable
}

/// A line under a source's status, and the action next to it.
struct SourceNote {
    let text: String
    var action: SourceRowAction?
    var isProblem = false
}

/// The words of Settings › Sources: a source's status as a row and the action next to it.
public enum SourcesCopy {
    /// A source's own status line: what it is doing with its files.
    static func content(for status: SourceStatus, now: Date = Date()) -> SourceStatusContent {
        let name = status.name
        switch status.phase {
        case .needsAccess:
            return SourceStatusContent(
                name: name, status: String(format: string("sources.needsAccess %@"), name), isProblem: true)
        case .failed:
            return SourceStatusContent(name: name, status: string("sources.failed"), isProblem: true)
        case .paused:
            return SourceStatusContent(name: name, status: string("sources.paused"))
        case .addingMeaning:
            return SourceStatusContent(
                name: name,
                status: String(format: string("sources.addingMeaning %lld %lld"), status.filesDone, status.filesTotal),
                progress: .determinate(done: Double(status.filesDone), total: Double(status.filesTotal)))
        case .indexing:
            return SourceStatusContent(
                name: name,
                status: String(format: string("sources.indexing %lld %lld"), status.filesDone, status.filesTotal),
                progress: .determinate(done: Double(status.filesDone), total: Double(status.filesTotal)))
        case .idle:
            return SourceStatusContent(name: name, status: upToDate(status, now: now))
        }
    }

    /// "Updated 5 min ago · 163 notes, 25 PDFs, 150 images".
    static func upToDate(_ status: SourceStatus, now: Date) -> String {
        var parts: [String] = []
        if let updated = status.updatedAt {
            let relative = updated.formatted(
                .relative(presentation: .numeric, unitsStyle: .abbreviated).locale(.current))
            parts.append(
                String(
                    format: string("sources.updated %@"),
                    now.timeIntervalSince(updated) < 45 ? string("sources.justNow") : relative))
        }
        let notes = status.counts["markdown", default: 0]
        let pdfs = status.counts["pdf", default: 0]
        let images = status.counts["image", default: 0]
        let others = status.counts.filter { !["markdown", "pdf", "image"].contains($0.key) }.values.reduce(0, +)
        var counts: [String] = []
        if notes > 0 { counts.append(String(format: string("sources.count.notes %lld"), notes)) }
        if pdfs > 0 { counts.append(String(format: string("sources.count.pdfs %lld"), pdfs)) }
        if images > 0 { counts.append(String(format: string("sources.count.images %lld"), images)) }
        if others > 0 { counts.append(String(format: string("sources.count.others %lld"), others)) }
        if !counts.isEmpty { parts.append(counts.joined(separator: ", ")) }
        return parts.isEmpty ? string("sources.upToDate") : parts.joined(separator: " · ")
    }

    /// The button that goes with a source's status line, if any.
    static func action(for status: SourceStatus) -> SourceRowAction? {
        switch status.phase {
        case .needsAccess: .chooseAgain
        case .failed: .tryAgain
        case .idle: .reindex
        case .indexing, .addingMeaning, .paused: nil
        }
    }

    /// The titles of the buttons.
    static func title(of action: SourceRowAction) -> String {
        switch action {
        case .chooseAgain: string("sources.action.chooseAgain")
        case .tryAgain: string("sources.action.tryAgain")
        case .cancel: string("sources.action.cancel")
        case .reindex: string("sources.action.reindex")
        case .downloadFiles: string("sources.action.downloadFiles")
        case .downloadModel: string("sources.action.downloadModel")
        case .showUnreadable: string("sources.action.showUnreadable")
        }
    }

    /// The extra lines under a source's status: files in iCloud, files that couldn't be read, words only.
    static func notes(for status: SourceStatus) -> [SourceNote] {
        var lines: [SourceNote] = []
        if status.inCloud > 0 {
            lines.append(
                SourceNote(
                    text: String(format: string("sources.inCloud %lld"), status.inCloud), action: .downloadFiles))
        }
        if !status.unreadable.isEmpty {
            lines.append(
                SourceNote(
                    text: String(format: string("sources.unreadable %lld"), status.unreadable.count),
                    action: .showUnreadable, isProblem: true))
        }
        if let reason = status.wordsOnlyReason, status.phase != .needsAccess {
            lines.append(SourceNote(text: String(format: string("sources.wordsOnly %@"), reason.message)))
        }
        return lines
    }

    // MARK: Search model

    /// The search model as a row of its own, or `nil` when it is ready (or running, with nothing to say).
    static func model(
        _ state: SearchModelState, megabytes: Int
    ) -> (content: SourceStatusContent, action: SourceRowAction?)? {
        let name = string("sources.model.name")
        switch state {
        case .ready:
            return (SourceStatusContent(name: name, status: string("sources.model.ready")), nil)
        case .loading:
            return (
                SourceStatusContent(name: name, status: string("sources.model.loading"), progress: .indeterminate), nil
            )
        case .notDownloaded:
            return (SourceStatusContent(name: name, status: string("sources.model.notDownloaded")), .downloadModel)
        case .waitingForWiFi:
            return (SourceStatusContent(name: name, status: string("sources.model.waiting")), .cancel)
        case .downloading(let received, let total):
            let done = Int(received / 1_000_000)
            let all = max(Int(total / 1_000_000), megabytes)
            return (
                SourceStatusContent(
                    name: name, status: String(format: string("sources.model.downloading %lld %lld"), done, all),
                    progress: .determinate(done: Double(received), total: Double(max(total, 1)))), .cancel
            )
        case .downloadFailed:
            return (SourceStatusContent(name: name, status: string("sources.model.failed"), isProblem: true), .tryAgain)
        case .noStorage:
            return (
                SourceStatusContent(
                    name: name, status: String(format: string("sources.model.noStorage %lld"), megabytes),
                    isProblem: true),
                .tryAgain
            )
        case .preparing:
            return (
                SourceStatusContent(name: name, status: string("sources.model.preparing"), progress: .indeterminate),
                nil
            )
        case .cannotRun:
            return (SourceStatusContent(name: name, status: string("sources.model.cannotRun"), isProblem: true), nil)
        }
    }

    static func string(_ key: String.LocalizationValue) -> String { String(localized: key, bundle: .module) }
}
