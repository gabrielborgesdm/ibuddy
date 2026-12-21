internal import Foundation

/// The note a write tool is about: where it is, and whether it has to be made.
struct NoteTarget: Equatable {
    /// The vault path, with `.md`.
    var path: String
    var isNew: Bool
    var isDaily: Bool

    var title: String { ObsidianVault.title(of: path) }
    var folder: String { (path as NSString).deletingLastPathComponent }

    /// Why a note can't be written.
    enum Failure: Error, Equatable {
        case empty
        case outsideVault
        case hidden
        case notANote(String)
        case noName
    }

    /// When and where a note is named, which decides what `daily` stands for.
    struct Moment {
        let date: Date
        let calendar: Calendar
        let locale: Locale
    }

    /// The note `name` stands for: `daily`, a vault path, or a title.
    ///
    /// An existing note wins; otherwise it is a new note in the folder the vault keeps new notes in (or the folder
    /// `name` gives).
    static func resolve(
        _ name: String, links: VaultLinks, settings: VaultSettings, at moment: Moment
    ) throws
        -> Self
    {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Failure.empty }
        if trimmed.caseInsensitiveCompare("daily") == .orderedSame {
            let path = VaultFiles.canonical(
                settings.dailyNotePath(for: moment.date, calendar: moment.calendar, locale: moment.locale))
            guard !ObsidianTools.isOutsideVault(path) else { throw Failure.outsideVault }
            let existing = links.paths.first { $0.lowercased() == path.lowercased() }
            return Self(path: existing ?? path, isNew: existing == nil, isDaily: true)
        }
        guard !ObsidianTools.isOutsideVault(trimmed) else { throw Failure.outsideVault }
        if let found = links.path(matching: trimmed) {
            guard VaultFiles.isNote(found) else { throw Failure.notANote(found) }
            guard !VaultFiles.isHidden(found) else { throw Failure.hidden }
            return Self(path: found, isNew: false, isDaily: false)
        }
        return try named(trimmed, links: links, settings: settings)
    }

    /// The note a name that matches no note stands for: a new note, unless it is another spelling of one that exists.
    private static func named(_ trimmed: String, links: VaultLinks, settings: VaultSettings) throws -> Self {
        var parts = trimmed.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var fileName = cleanedName(parts.popLast() ?? "")
        if fileName.lowercased().hasSuffix(".md") { fileName = String(fileName.dropLast(3)) }
        fileName = fileName.trimmingCharacters(in: .whitespaces)
        guard !fileName.isEmpty else { throw Failure.noName }
        let folder = parts.isEmpty ? settings.newNoteFolder : parts.joined(separator: "/")
        let path = VaultFiles.canonical((folder.isEmpty ? "" : folder + "/") + fileName + ".md")
        guard !VaultFiles.isHidden(path) else { throw Failure.hidden }
        // A name that is only a different spelling of a note that exists is that note.
        if let existing = links.paths.first(where: { $0.lowercased() == path.lowercased() }) {
            return Self(path: existing, isNew: false, isDaily: false)
        }
        return Self(path: path, isNew: true, isDaily: false)
    }

    /// A file name without the characters Obsidian and the file system don't allow in one.
    static func cleanedName(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "\\:*?\"<>|#^[]/").union(.controlCharacters)
        return String(name.unicodeScalars.filter { !forbidden.contains($0) })
            .trimmingCharacters(in: .whitespaces)
    }
}
