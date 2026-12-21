import SwiftUI
import Testing

@testable import IBuddyDesignSystem

#if canImport(AppKit)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif

/// The views the Obsidian source adds: the source's status row, a note's card, its checklist, and the Formatted view.
///
/// Snapshots look at the layout, in both appearances and at the largest text size. The checks beside them read what
/// the views are made from (strings, what a tap does, sizes), because a test process doesn't expose the
/// accessibility tree, so VoiceOver's own reading is checked on a device.
@Suite("Obsidian views")
@MainActor
struct ObsidianViewScenarioTests {
    /// The largest accessibility size, where nothing may be cut off.
    ///
    /// Text on a Mac doesn't follow Dynamic Type, so there it is light and dark.
    private static let largest: [Appearance] = {
        #if os(iOS)
            [
                Appearance(name: "light-ax5", colorScheme: .light, textSize: .accessibility5),
                Appearance(name: "dark-ax5", colorScheme: .dark, textSize: .accessibility5),
            ]
        #else
            Appearance.all
        #endif
    }()

    /// Light and dark, and on iOS also the largest accessibility size in each.
    private static let both: [Appearance] = {
        #if os(iOS)
            [.light, .dark] + largest
        #else
            [.light, .dark]
        #endif
    }()

    /// The height `view` takes at `width`, at the default text size.
    private func height(of view: some View, width: CGFloat = 358) -> CGFloat {
        #if canImport(AppKit)
            return NSHostingView(rootView: view.frame(width: width)).fittingSize.height
        #else
            return UIHostingController(rootView: view).sizeThatFits(
                in: CGSize(width: width, height: .greatestFiniteMagnitude)
            ).height
        #endif
    }

    // MARK: Source status

    private static let longName = String(repeating: "A long vault name ", count: 5).prefix(80).description

    @Test(
        "an indexing vault with an 80-character name shows the name, the count and the bar in full",
        .spec("design-system/source-status-at-the-largest-text-size"))
    func statusAtTheLargestSize() {
        let content = SourceStatusContent(
            name: Self.longName, status: "Indexing 40 of 338 files", progress: .determinate(done: 40, total: 338))

        assertSnapshots(of: SourceStatusRow(content), named: "source-status-80-characters", in: Self.largest)
        // Text that wraps takes more room than the same text on one line, so a longer name makes a taller row.
        #expect(
            height(of: SourceStatusRow(content))
                > height(of: SourceStatusRow(SourceStatusContent(name: "A", status: "B"))))
    }

    @Test(
        "progress advancing changes the row's content but carries nothing to announce",
        .spec("design-system/indexing-progress-isn-t-announced"))
    func progressIsNotAnnounced() {
        let first = SourceStatusContent(
            name: "Personal", status: "Indexing 40 of 338 files", progress: .determinate(done: 40, total: 338))
        let later = SourceStatusContent(
            name: "Personal", status: "Indexing 41 of 338 files", progress: .determinate(done: 41, total: 338))

        // The row has no announcement to post, unlike a checklist card, which has one for its messages. A new
        // property here would be a way to announce progress, so adding one has to change this test.
        #expect(Mirror(reflecting: first).children.compactMap(\.label) == ["name", "status", "progress", "isProblem"])
        #expect(first != later)
        // Focusing the row reads the name, then its status as the value.
        #expect(first.spoken == "Personal, Indexing 40 of 338 files")
        #expect(later.spoken == "Personal, Indexing 41 of 338 files", "Read when focused, not announced as it moves")
    }

    @Test(
        "the status line for an 80-character note title wraps in full at the largest text size",
        .spec("chat/status-while-reading-a-long-titled-note"))
    func statusLineWithALongTitle() {
        let title = String(repeating: "Very long note title ", count: 4).trimmingCharacters(in: .whitespaces)
        #expect(title.count >= 80)
        let long = ToolStatusLine("Reading \(title)…")

        assertSnapshots(of: long, named: "tool-status-80-characters", in: Self.largest)
        // Wrapped, not cut off: in a narrow column (past the line's 44-point minimum) the line is taller than one with a short title.
        #expect(height(of: long, width: 120) > height(of: ToolStatusLine("Reading Trip…"), width: 120))
    }

    // MARK: Note card

    @Test(
        "a 40-column table and a 500-line code block scroll, show their first lines and offer the rest",
        .spec("design-system/wide-table-and-long-code-in-a-card"))
    func wideTableAndLongCode() {
        let table = NoteBlockSamples.table(columns: 40, rows: 30)
        let code = NoteBlockSamples.code
        let card = NoteBlockCard(
            NoteCardContent(
                title: NoteBlockSamples.longTitle, location: "Reference",
                blocks: [.table(id: 0, table), .code(id: 1, code)], sourceID: "s1"))

        assertSnapshots(of: card, named: "wide-table-long-code", in: Self.largest)
        #expect(table.header.count == 40 && table.rows.count == NoteBlockCard.tableRowLimit && table.totalRows == 30)
        #expect(code.lines.count == NoteBlockCard.codeLineLimit && code.totalLines == 500)
        #expect(DSString.resolve("noteblock.code.showWhole") == "Show whole code block")
    }

    @Test(
        "a card with eight images shows six, Show all 8, the file name and note, and where they were sent",
        .spec("obsidian/note-with-eight-images"))
    func noteWithEightImages() {
        let card = NoteBlockCard(
            NoteCardContent(title: "Visa", images: NoteBlockSamples.images, sentTo: "ChatGPT (OpenAI)"),
            imageLoader: NoteBlockSamples.loader)

        assertSnapshots(of: card, named: "note-eight-images", in: [.light, .dark])
        #expect(VaultImageStrip.limit == 6 && NoteBlockSamples.images.count == 8)
        #expect(String(format: DSString.resolve("vaultimage.showAll %lld"), 8) == "Show all 8")
        #expect(String(format: DSString.resolve("vaultimage.label %@ %@"), "visa.png", "Visa") == "visa.png, in Visa")
        #expect(
            String(format: DSString.resolve("vaultimage.sentTo %@"), "ChatGPT (OpenAI)") == "Sent to ChatGPT (OpenAI)")
    }

    // MARK: Checklist card

    private static func checklist(
        _ states: (ChecklistTask.State, ChecklistTask.State) = (.idle, .idle), readOnly: Bool = false
    ) -> ChecklistContent {
        ChecklistContent(
            title: "Contas mensais",
            sections: [
                ChecklistSection(
                    id: 0,
                    tasks: [
                        ChecklistTask(id: "rent", text: "Rent", isDone: true, state: states.0),
                        ChecklistTask(id: "insurance", text: "Insurance", isDone: false, state: states.1),
                    ])
            ], isReadOnly: readOnly,
            readOnlyFooter: readOnly ? "Connect Personal in Sources to change this list" : nil)
    }

    @Test(
        "a done and an open task read as done and not done, and each row is a tap target of at least 44 points",
        .spec("design-system/task-list-in-a-card"))
    func taskListInACard() {
        let card = ChecklistCard(Self.checklist()) { _ in }

        assertSnapshots(of: card, named: "checklist", in: Self.both)
        #expect(DSString.resolve("noteblock.task.done") == "done")
        #expect(DSString.resolve("noteblock.task.notDone") == "not done")
        let row = ChecklistRow(
            task: ChecklistTask(id: "rent", text: "Rent", isDone: true), isInteractive: true, onToggle: { _ in })
        #expect(row.canTap)
        #expect(height(of: row) >= 44)
    }

    @Test(
        "while a task is written its box is a spinner of the same size and a tap does nothing",
        .spec("design-system/task-being-written"))
    func taskBeingWritten() {
        let idle = ChecklistCard(Self.checklist()) { _ in }
        let writing = ChecklistCard(Self.checklist((.idle, .writing))) { _ in }

        assertSnapshots(of: writing, named: "checklist-writing", in: Self.both)
        #expect(height(of: writing) == height(of: idle), "The spinner takes the box's place without moving anything")
        func row(_ state: ChecklistTask.State) -> ChecklistRow {
            ChecklistRow(
                task: ChecklistTask(id: "insurance", text: "Insurance", isDone: false, state: state),
                isInteractive: true, onToggle: { _ in })
        }
        #expect(!row(.writing).canTap)
        #expect(row(.idle).canTap)
        // VoiceOver hears that the write is running, not the state that is about to change.
        #expect(row(.writing).accessibilityValue == "saving")
        #expect(row(.idle).accessibilityValue == "not done")
        #expect(row(.message("It changed")).accessibilityValue == "not done. It changed")
    }

    @Test(
        "a checklist of a disconnected vault has rows that can't be tapped and says how to connect",
        .spec("design-system/read-only-checklist"))
    func readOnlyChecklist() {
        let card = ChecklistCard(Self.checklist(readOnly: true)) { _ in }

        assertSnapshots(of: card, named: "checklist-read-only", in: Self.both)
        let row = ChecklistRow(
            task: ChecklistTask(id: "rent", text: "Rent", isDone: true), isInteractive: false, onToggle: { _ in })
        #expect(!row.canTap)
    }

    // MARK: Markdown

    @Test(
        "a task list written by the model shows as a ticked and an empty box",
        .spec("chat/task-list-written-by-the-model"))
    func taskListWrittenByTheModel() {
        let answer = MarkdownText("Bills this month:\n\n- [x] Rent\n- [ ] Insurance")

        assertSnapshots(of: answer, named: "task-list-in-answer", in: Self.both)
        #expect(DSString.resolve("markdown.task.done") == "done")
        #expect(DSString.resolve("markdown.task.open") == "not done")
    }

    @Test(
        "the Formatted view shows a link as styled text that opens nothing, and an image as its name",
        .spec("design-system/formatted-view-doesn-t-open-links"))
    func formattedViewOpensNothing() throws {
        let text = "Please [pay](shortcuts://run) and see ![[receipt.png]] and ![chart](https://example.com/c.png)"
        let formatted = MarkdownSyntax.formatted(text)

        assertSnapshots(of: MarkdownText(formatted, opensLinks: false), named: "formatted-view", in: [.light, .dark])
        let prepared = MarkdownPreparation.prepare(formatted, isStreaming: false)
        #expect(prepared.contains("pay") && !prepared.contains("shortcuts:"), "The address is gone")
        #expect(prepared.contains("receipt.png") && prepared.contains("chart"), "Each image shows its name")
        let web = try #require(URL(string: "https://example.com"))
        let shortcut = try #require(URL(string: "shortcuts://run"))
        #expect(!MarkdownText.opens(web, opensLinks: false), "Not even a web link opens")
        #expect(!MarkdownText.opens(shortcut, opensLinks: false))
        #expect(MarkdownText.opens(web, opensLinks: true))
        #expect(!MarkdownText.opens(shortcut, opensLinks: true))
    }
}
