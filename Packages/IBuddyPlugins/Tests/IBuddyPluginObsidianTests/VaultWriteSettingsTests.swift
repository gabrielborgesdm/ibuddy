import Foundation
import Testing

@testable import IBuddyPluginObsidian

@Suite("Obsidian vault settings for writes")
struct VaultWriteSettingsTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Lisbon") ?? .gmt
        return calendar
    }
    private let english = Locale(identifier: "en_US")
    /// Monday 21 December 2026, 08:05 in Lisbon.
    private var date: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 8, minute: 5)) ?? .now
    }

    private func format(_ pattern: String, locale: Locale? = nil) -> String {
        MomentFormat.string(from: date, format: pattern, calendar: calendar, locale: locale ?? english)
    }

    @Test("Moment tokens format a date the way Obsidian names a daily note")
    func dateFormats() {
        #expect(format("YYYY-MM-DD") == "2026-12-21")
        #expect(format("DD-MM-YYYY") == "21-12-2026")
        #expect(format("YY/M/D") == "26/12/21")
        #expect(format("dddd, MMMM D") == "Monday, December 21")
        #expect(format("ddd MMM DD") == "Mon Dec 21")
        #expect(format("YYYY [Week of] dddd") == "2026 Week of Monday")
        #expect(format("YYYY-MM-DD HH:mm") == "2026-12-21 08:05")
        #expect(format("dddd", locale: Locale(identifier: "pt_PT")).lowercased().hasPrefix("segunda"))
    }

    @Test("a daily note's path comes from its folder and format")
    func dailyPath() {
        let daily = Data(#"{"folder":"/Daily/","format":"YYYY/MM/YYYY-MM-DD","template":"Templates/Daily"}"#.utf8)
        let settings = VaultSettings(dailyNotes: daily)
        #expect(settings.dailyNotePath(for: date, calendar: calendar, locale: english) == "Daily/2026/12/2026-12-21.md")
        #expect(settings.dailyNotesTemplatePath == "Templates/Daily.md")
        #expect(VaultSettings().dailyNotePath(for: date, calendar: calendar, locale: english) == "2026-12-21.md")
        #expect(VaultSettings().dailyNotesTemplatePath == nil)
    }

    @Test("a template gets its date, time and title")
    func templates() {
        let template = "# {{title}}\nDate: {{date}} ({{ date:dddd }})\nTime: {{time}} / {{time:HH}}h\n{{unknown}}"
        let filled = NoteTemplate.fill(
            template, title: "2026-12-21", dateFormat: "YYYY-MM-DD",
            at: NoteTarget.Moment(date: date, calendar: calendar, locale: english))
        #expect(filled == "# 2026-12-21\nDate: 2026-12-21 (Monday)\nTime: 08:05 / 08h\n{{unknown}}")
    }

    @Test("Obsidian's new note and attachment settings are read, with its defaults")
    func newNoteAndAttachments() {
        #expect(VaultSettings().newNoteLocation == .root && VaultSettings().newNoteFolder == "")
        let folder = VaultSettings(
            app: Data(
                #"{"newFileLocation":"folder","newFileFolderPath":"Inbox/","attachmentFolderPath":"./media"}"#.utf8))
        #expect(folder.newNoteFolder == "Inbox")
        #expect(folder.attachmentFolder(forNoteAt: "Trips/Lisbon trip.md") == "Trips/media")
        #expect(folder.attachmentFolder(forNoteAt: "Rent.md") == "media")
        let current = VaultSettings(app: Data(#"{"newFileLocation":"current","attachmentFolderPath":"./"}"#.utf8))
        #expect(current.newNoteFolder == "" && current.attachmentFolder(forNoteAt: "Trips/Lisbon trip.md") == "Trips")
        let fixed = VaultSettings(app: Data(#"{"attachmentFolderPath":"Attachments"}"#.utf8))
        #expect(fixed.attachmentFolder(forNoteAt: "Trips/Lisbon trip.md") == "Attachments")
        #expect(
            VaultSettings(app: Data(#"{"attachmentFolderPath":"/"}"#.utf8)).attachmentFolder(forNoteAt: "a/b.md") == "")
    }
}
