import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyDesignSystem
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import Testing

@testable import IBuddyUI

/// What a turn that reads notes shows in the chat: the status, the chips, the Sources and the footnote.
@Suite("Chat: notes")
@MainActor
struct ChatNoteScenarioTests {
    private struct Rig {
        let runner: PreviewTurnRunner
        let model: ChatModel
        let heard: ChatTurnScenarioTests.Heard
    }

    private func rig() -> Rig {
        let runner = PreviewTurnRunner()
        let heard = ChatTurnScenarioTests.Heard()
        let model = ChatModel(
            conversationID: UUID(), runner: runner, clipboard: RecordingClipboard(), announce: { heard.all.append($0) })
        return Rig(runner: runner, model: model, heard: heard)
    }

    private func note(_ id: String, _ path: String, title: String, section: String? = nil) -> NoteCitation {
        NoteCitation(
            id: id, kind: .note, title: title, pluginID: "ibuddy.obsidian", sourceID: "vault", documentID: path,
            section: section)
    }

    private func finish(_ rig: Rig) async {
        rig.runner.emit(.finished(.completed))
        rig.runner.finish()
        _ = await eventually { !rig.model.isStreaming }
    }

    private func ask(_ rig: Rig, _ question: String) {
        rig.model.draft = question
        rig.model.send()
    }

    private func lastAnswer(_ model: ChatModel) -> (item: ChatItem, context: AnswerContext)? {
        model.items.last { $0.assistantText != nil }.flatMap { item in model.answers[item.id].map { (item, $0) } }
    }

    @Test(
        "an answer that cites a section is a chip, and tapping it opens the note at that section",
        .spec("chat/note-citation-chip"))
    func noteChip() async throws {
        let rig = rig()
        ask(rig, "When am I traveling back?")
        rig.runner.emit(
            .noteCitation(note("n1", "Trips/Lisbon trip.md", title: "Lisbon trip", section: "Return flight")))
        rig.runner.emit(.text("You fly back on 14 March ([Lisbon trip](ibuddy-source://n1))."))
        await finish(rig)

        let answer = try #require(lastAnswer(rig.model))
        let ledger = rig.model.sourceLedger(for: answer.item.id)
        let found = Citations.extract(try #require(answer.item.assistantText), ledger: ledger)
        #expect(found.links == [.source(id: "n1", title: "Lisbon trip")])
        #expect(found.text == "You fly back on 14 March.")
        #expect(!ledger.fileIDs.contains("n1"), "A note, not a file")
        #expect(NoteCitationChip.accessibilityLabel(for: .note, title: "Lisbon trip") == "Note: Lisbon trip")

        rig.model.openSource("n1")
        #expect(
            rig.model.openedSource?.section == "Return flight"
                && rig.model.openedSource?.documentID == "Trips/Lisbon trip.md")
    }

    @Test(
        "a cited PDF page is a chip with the file's name, and its Sources row says the page",
        .spec("chat/file-citation-chip"))
    func fileChip() async throws {
        let rig = rig()
        ask(rig, "What does the report say?")
        let report = NoteCitation(
            id: "f1", kind: .file, title: "Report.pdf", pluginID: "ibuddy.obsidian", sourceID: "vault",
            documentID: "Attachments/Report.pdf", page: 4)
        rig.runner.emit(.noteCitation(report))
        rig.runner.emit(.text("It says so on page 4 ([Report.pdf](ibuddy-source://f1))."))
        await finish(rig)

        let answer = try #require(lastAnswer(rig.model))
        let found = Citations.extract(
            try #require(answer.item.assistantText), ledger: rig.model.sourceLedger(for: answer.item.id))
        #expect(found.links == [.source(id: "f1", title: "Report.pdf")])
        #expect(rig.model.sourceLedger(for: answer.item.id).fileIDs == ["f1"], "The chip is told it is a file")
        #expect(NoteCitationChip.accessibilityLabel(for: .file, title: "Report.pdf") == "File: Report.pdf")
        let row = try #require(answer.context.sources.first)
        #expect(row.kind == .file && row.title == "Report.pdf" && row.detail == "p. 4")
    }

    @Test(
        "two notes and a web page are listed in Sources, the notes first, and the answer announces three",
        .spec("chat/sources-with-notes-and-web-pages"))
    func sourcesWithNotesAndWebPages() async throws {
        let rig = rig()
        ask(rig, "Plan my trip")
        rig.runner.emit(
            .noteCitation(note("n1", "Trips/Lisbon trip.md", title: "Lisbon trip", section: "Return flight")))
        rig.runner.emit(.noteCitation(note("n2", "Trips/Packing.md", title: "Packing")))
        rig.runner.emit(.citation(ChatWebSearchScenarioTests.apple))
        rig.runner.emit(
            .text(
                "See ([Lisbon trip](ibuddy-source://n1)), ([Packing](ibuddy-source://n2)) and ([apple.com](https://www.apple.com/))."
            ))
        await finish(rig)

        let sources = try #require(lastAnswer(rig.model)).context.sources
        #expect(sources.map(\.kind) == [.note, .note, .web], "Notes above Web")
        #expect(sources.map(\.title).prefix(2) == ["Lisbon trip", "Packing"])
        #expect(sources.first?.detail == "Return flight", "Each with where the passage is")
        #expect(rig.heard.all.last == "IBuddy answered, with 3 sources")
    }

    @Test(
        "a long note title in the status is announced once and in full",
        .spec("chat/status-while-reading-a-long-titled-note"))
    func longTitleStatus() async throws {
        let rig = rig()
        let title = String(repeating: "Very long note title ", count: 4).trimmingCharacters(in: .whitespaces)
        let status = "Reading \(title)…"
        ask(rig, "What is in it?")
        rig.runner.emit(.toolStatus(status))
        rig.runner.emit(.toolStatus(status))
        #expect(await eventually { rig.model.toolActivity == .running(status) })

        #expect(rig.heard.all.filter { $0 == status }.count == 1, "VoiceOver hears it once")
        #expect(title.count >= 80, "A title as long as the scenario's")
    }

    @Test("two searches that matched by words give one footnote", .spec("chat/words-only-footnote"))
    func wordsOnlyFootnote() async throws {
        let rig = rig()
        ask(rig, "What is in my notes?")
        rig.runner.emit(.searchedByWordsOnly(.modelDownloading))
        rig.runner.emit(.searchedByWordsOnly(.modelDownloading))
        rig.runner.emit(.text("Here is what I found."))
        await finish(rig)

        let reason = try #require(lastAnswer(rig.model)?.item.wordsOnlyReason)
        #expect(reason == .modelDownloading)
        #expect(
            String(format: SourcesCopy.string("chat.wordsOnly %@"), reason.message)
                == "Searched your notes by words only: the search model is still downloading.")
        #expect(rig.model.items.filter { $0.wordsOnlyReason != nil }.count == 1, "One footnote under the answer")
        // The footnote is drawn inside the answer's own view, after its text, so VoiceOver reads it after the answer.
        #expect(lastAnswer(rig.model)?.item.id == rig.model.items.last { $0.wordsOnlyReason != nil }?.id)
    }
}
