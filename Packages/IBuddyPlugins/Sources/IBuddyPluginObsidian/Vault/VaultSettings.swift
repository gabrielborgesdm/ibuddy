internal import Foundation

/// What a vault says about itself in its `.obsidian` folder, with Obsidian's own defaults.
///
/// They drive link resolution, and where the write tools put a new note, a daily note or an attachment.
struct VaultSettings: Equatable, Sendable {
    /// Where Obsidian puts a note made without a folder.
    enum NewNoteLocation: Equatable, Sendable {
        /// The vault's root.
        case root
        /// The folder of the note that is open. A tool has none, so it is the root too.
        case current
        /// A fixed folder.
        case folder(String)
    }

    /// Where new attachments go: `""` for the vault's root, `"./"` for the note's own folder, `"./Sub"` for a
    /// folder under it, or a folder.
    var attachmentFolder = ""
    /// How new links are written: `shortest`, `relative` or `absolute`.
    var linkFormat = "shortest"
    /// Whether new links are Markdown links rather than wikilinks.
    var usesMarkdownLinks = false
    /// Where a new note goes.
    var newNoteLocation = NewNoteLocation.root
    /// The folder of daily notes, `""` for the vault's root.
    var dailyNotesFolder = ""
    /// The date format of a daily note's name, in Moment's tokens.
    var dailyNotesFormat = "YYYY-MM-DD"
    /// The note a new daily note is made from, as a path with or without `.md`.
    ///
    /// Empty for none.
    var dailyNotesTemplate = ""

    /// Reads the settings files' contents.
    ///
    /// A missing or unreadable file leaves the defaults.
    init(app: Data? = nil, dailyNotes: Data? = nil) {
        if let app, let json = (try? JSONSerialization.jsonObject(with: app)) as? [String: Any] {
            readApp(json)
        }
        if let dailyNotes, let json = (try? JSONSerialization.jsonObject(with: dailyNotes)) as? [String: Any] {
            readDailyNotes(json)
        }
    }

    private mutating func readApp(_ json: [String: Any]) {
        if let path = json["attachmentFolderPath"] as? String {
            attachmentFolder = Self.normalizedFolder(path, keepingRelative: true)
        }
        if let format = json["newLinkFormat"] as? String { linkFormat = format }
        if let markdown = json["useMarkdownLinks"] as? Bool { usesMarkdownLinks = markdown }
        switch json["newFileLocation"] as? String {
        case "current": newNoteLocation = .current
        case "folder":
            let folder = Self.normalizedFolder(json["newFileFolderPath"] as? String ?? "", keepingRelative: false)
            newNoteLocation = folder.isEmpty ? .root : .folder(folder)
        default: newNoteLocation = .root
        }
    }

    private mutating func readDailyNotes(_ json: [String: Any]) {
        if let folder = json["folder"] as? String {
            dailyNotesFolder = Self.normalizedFolder(folder, keepingRelative: false)
        }
        if let format = json["format"] as? String, !format.isEmpty { dailyNotesFormat = format }
        if let template = json["template"] as? String {
            dailyNotesTemplate = template.trimmingCharacters(in: .whitespaces)
        }
    }

    /// A folder setting as a vault path: no leading or trailing `/`. `/` and an empty value are the root.
    private static func normalizedFolder(_ path: String, keepingRelative: Bool) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        if keepingRelative, trimmed == "./" || trimmed == "." { return "./" }
        var parts = trimmed.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if keepingRelative, trimmed.hasPrefix("./") {
            parts.removeAll { $0 == "." }
            return "./" + parts.joined(separator: "/")
        }
        return parts.joined(separator: "/")
    }

    // MARK: Where things go

    /// The folder for a new note named without one.
    var newNoteFolder: String {
        switch newNoteLocation {
        case .root, .current: ""
        case .folder(let folder): folder
        }
    }

    /// The folder an attachment saved for the note at `notePath` goes to, `""` for the vault's root.
    func attachmentFolder(forNoteAt notePath: String) -> String {
        let noteFolder = (notePath as NSString).deletingLastPathComponent
        if attachmentFolder == "./" { return noteFolder }
        if attachmentFolder.hasPrefix("./") {
            let sub = String(attachmentFolder.dropFirst(2))
            return noteFolder.isEmpty ? sub : noteFolder + "/" + sub
        }
        return attachmentFolder
    }

    /// The path of the daily note for `date`, with `.md`.
    func dailyNotePath(for date: Date, calendar: Calendar, locale: Locale) -> String {
        let name = MomentFormat.string(from: date, format: dailyNotesFormat, calendar: calendar, locale: locale)
        // A format may hold `/`, which Obsidian turns into folders.
        return (dailyNotesFolder.isEmpty ? "" : dailyNotesFolder + "/") + name + ".md"
    }

    /// The vault path of the template note, with `.md`, or `nil` when there is none.
    var dailyNotesTemplatePath: String? {
        guard !dailyNotesTemplate.isEmpty else { return nil }
        let path = dailyNotesTemplate.split(separator: "/", omittingEmptySubsequences: true).joined(separator: "/")
        return path.lowercased().hasSuffix(".md") ? path : path + ".md"
    }
}

/// Formats a date with Moment's tokens, the way Obsidian names daily notes: `YYYY`, `YY`, `MMMM`, `MMM`, `MM`,
/// `M`, `DD`, `D`, `dddd`, `ddd`, `HH`, `mm`, with text in `[brackets]` left as it is.
enum MomentFormat {
    static func string(from date: Date, format: String, calendar: Calendar, locale: Locale) -> String {
        var calendar = calendar
        calendar.locale = locale
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: date)
        let year = parts.year ?? 0
        let month = parts.month ?? 1
        let day = parts.day ?? 1
        func two(_ value: Int) -> String { String(format: "%02d", value) }
        var formatter: DateFormatter {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.locale = locale
            formatter.timeZone = calendar.timeZone
            return formatter
        }
        let tokens: [(String, () -> String)] = [
            ("YYYY", { String(format: "%04d", year) }),
            ("YY", { two(year % 100) }),
            ("MMMM", { formatter.standaloneMonthSymbols[month - 1] }),
            ("MMM", { formatter.shortStandaloneMonthSymbols[month - 1] }),
            ("MM", { two(month) }),
            ("M", { String(month) }),
            ("DD", { two(day) }),
            ("D", { String(day) }),
            ("dddd", { formatter.standaloneWeekdaySymbols[(parts.weekday ?? 1) - 1] }),
            ("ddd", { formatter.shortStandaloneWeekdaySymbols[(parts.weekday ?? 1) - 1] }),
            ("HH", { two(parts.hour ?? 0) }),
            ("mm", { two(parts.minute ?? 0) }),
        ]
        var result = ""
        var index = format.startIndex
        scan: while index < format.endIndex {
            if format[index] == "[", let close = format[index...].firstIndex(of: "]") {
                result += format[format.index(after: index)..<close]
                index = format.index(after: close)
                continue
            }
            for (token, value) in tokens where format[index...].hasPrefix(token) {
                result += value()
                index = format.index(index, offsetBy: token.count)
                continue scan
            }
            result.append(format[index])
            index = format.index(after: index)
        }
        return result
    }
}

/// Fills a daily note's template: `{{date}}`, `{{date:FORMAT}}`, `{{time}}`, `{{time:FORMAT}}` and `{{title}}`.
enum NoteTemplate {
    /// - Parameters:
    ///   - template: The template note's text.
    ///   - title: The new note's name, without `.md`, which `{{title}}` becomes.
    ///   - dateFormat: What `{{date}}` becomes without its own format: the daily note's name format.
    ///   - moment: The day and time that `{{date}}` and `{{time}}` show, and how they are formatted.
    /// - Returns: The template with its placeholders filled.
    static func fill(_ template: String, title: String, dateFormat: String, at moment: NoteTarget.Moment) -> String {
        template.replacing(#/\{\{\s*(date|time|title)\s*(?::\s*([^}]*?))?\s*\}\}/#) { match in
            switch match.output.1 {
            case "title": return title
            case "time":
                let format = match.output.2.map(String.init) ?? "HH:mm"
                return MomentFormat.string(
                    from: moment.date, format: format, calendar: moment.calendar, locale: moment.locale)
            default:
                let format = match.output.2.map(String.init) ?? dateFormat
                return MomentFormat.string(
                    from: moment.date, format: format, calendar: moment.calendar, locale: moment.locale)
            }
        }
    }
}
