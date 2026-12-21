import Foundation
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyAgent

/// What the agent promises about tools that write on the user's behalf.
///
/// They are never "always allowed", and about
/// the attachments such a tool can reach. These can't be checked by hand.
@Suite("Write tools: no always allow, current attachments only")
struct WriteToolGuardTests {  // swiftlint:disable:this type_body_length
    private let arguments: JSONValue = .object(["note": .string("Senhas")])
    private let parameters: JSONSchema = .object(properties: ["note": .string()], required: ["note"])

    /// An always-allow store that already holds the tool, as if the user had chosen it in an older build.
    private final class Granted: AlwaysAllowStore {
        func isAlwaysAllowed(_: ToolID) -> Bool { true }
        func allowAlways(_: ToolID) { granted.withLock { $0 += 1 } }
        let granted = Mutex(0)
    }

    private func run(
        _ tool: FakeTool, messages: [ChatMessage] = [.user("go")], presenter: RecordingConfirmationPresenter,
        store: any AlwaysAllowStore = NoAlwaysAllow(), attachments: (any AttachmentStore)? = nil,
        context: ToolContext = ToolContext()
    ) async throws {
        let provider = MockProvider(
            capabilities: .mock(supportsVision: true),
            responses: [.toolCall(name: tool.name, arguments: arguments), .text("Done.")])
        let orchestrator = Orchestrator(
            catalog: makeCatalog([tool]), providers: [provider], confirmations: presenter, alwaysAllow: store,
            router: OfferEverythingRouter(), attachments: attachments)
        _ = try await orchestrator.run(TurnRequest(messages: messages, context: context)).collectAll()
    }

    @Test("a stored Always allow grant doesn't skip the confirmation of a tool that isn't always-allowable")
    func storedGrantIgnored() async throws {
        let tool = FakeTool(
            name: "add_to_note", parameters: parameters, effect: .write, summary: "Add to Senhas",
            alwaysAllowable: false)
        let presenter = RecordingConfirmationPresenter(answers: [.deny])
        try await run(tool, presenter: presenter, store: Granted())
        #expect(presenter.requests.count == 1, "It asked although the user had always allowed it")
        #expect(presenter.requests.first?.allowsAlwaysAllow == false, "and offered no Always allow")
        #expect(tool.calls.isEmpty, "The declined call didn't run")

        // The control: an ordinary write tool with the same grant runs without asking.
        let ordinary = FakeTool(name: "add_to_note", parameters: parameters, effect: .write, summary: "Add to Senhas")
        let silent = RecordingConfirmationPresenter(answers: [.deny])
        try await run(ordinary, presenter: silent, store: Granted())
        #expect(silent.requests.isEmpty && ordinary.calls.count == 1)
    }

    @Test("choosing Always allow for such a tool is not remembered")
    func choiceNotRemembered() async throws {
        let tool = FakeTool(
            name: "add_to_note", parameters: parameters, effect: .write, summary: "Add", alwaysAllowable: false)
        let store = Granted()
        try await run(
            tool, presenter: RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: true)]), store: store)
        #expect(store.granted.withLock { $0 } == 0)
        #expect(tool.calls.count == 1)
    }

    @Test("a call can be destructive by its arguments")
    func destructiveByArguments() async throws {
        let tool = FakeTool(
            name: "edit_note", parameters: parameters, effect: .write, summary: "Remove the line",
            alwaysAllowable: false, destructiveWhen: { $0["note"]?.stringValue == "Senhas" })
        let presenter = RecordingConfirmationPresenter(answers: [.deny])
        try await run(tool, presenter: presenter)
        #expect(presenter.requests.first?.isDestructive == true)
    }

    private func file(_ name: String) -> ConversationFile {
        ConversationFile(id: UUID(), name: name, typeIdentifier: "public.jpeg", size: 10)
    }

    @Test("the conversation's files are described to a write tool that always asks, and to no other")
    func conversationFilesOnlyForToolsThatAlwaysAsk() async throws {
        let files = [file("new.jpg"), file("old.jpg")]
        let context = ToolContext(conversationFiles: files)
        let asks = FakeTool(
            name: "save_to_vault", parameters: parameters, effect: .write, summary: "Save", alwaysAllowable: false,
            usesAttachments: true)
        try await run(
            asks, presenter: RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)]), context: context)
        #expect(asks.summaryContexts.first?.conversationFiles == files)
        #expect(asks.runContexts.first?.conversationFiles == files)

        // A tool the user may always allow runs without asking, so injected text could make it reach a file.
        let always = FakeTool(
            name: "save_to_vault", parameters: parameters, effect: .write, summary: "Save", usesAttachments: true)
        try await run(
            always, presenter: RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)]),
            store: Granted(), context: context)
        #expect(always.calls.count == 1)
        #expect(always.summaryContexts.first?.conversationFiles.isEmpty == true)
        #expect(always.runContexts.first?.conversationFiles.isEmpty == true)

        let reader = FakeTool(name: "lookup", parameters: parameters, effect: .read)
        try await run(reader, presenter: RecordingConfirmationPresenter(), context: context)
        #expect(reader.runContexts.first?.conversationFiles.isEmpty == true)
    }

    @Test("what the user approved reaches the call that runs")
    func approvedSummaryReachesRun() async throws {
        let tool = FakeTool(
            name: "add_to_note", parameters: parameters, effect: .write, summary: "Add to Senhas",
            alwaysAllowable: false)
        try await run(tool, presenter: RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)]))
        #expect(tool.runContexts.first?.approvedSummary == "Add to Senhas")

        // A read changes nothing, so nothing is approved.
        let reader = FakeTool(name: "lookup", parameters: parameters, effect: .read, summary: "Look up")
        try await run(reader, presenter: RecordingConfirmationPresenter())
        #expect(reader.runContexts.first?.approvedSummary == nil)
    }

    @Test(
        "what the user edited reaches the tool apart from the model's arguments, and the model is told",
        .spec("plugin-sdk/the-user-s-edit-reaches-the-tool"))
    func userEditsReachTheTool() async throws {
        let tool = FakeTool(
            name: "add_to_note", parameters: parameters, effect: .write, alwaysAllowable: false,
            confirmation: { _, context in
                let text = context.userEdits?.values["text"] ?? "original"
                let field = ConfirmationForm.Field(key: "text", label: "Text", kind: .markdown, value: text)
                return ToolConfirmation(
                    summary: "Add: \(text)", details: ConfirmationDetails(form: ConfirmationForm(fields: [field])))
            })
        let presenter = RecordingConfirmationPresenter(
            answers: [.approveEdited(ConfirmationEdits(values: ["text": "my words"]), alwaysAllow: false)])
        let provider = MockProvider(
            capabilities: .mock(), responses: [.toolCall(name: tool.name, arguments: arguments), .text("Done.")])
        let orchestrator = Orchestrator(
            catalog: makeCatalog([tool]), providers: [provider], confirmations: presenter,
            alwaysAllow: NoAlwaysAllow(), router: OfferEverythingRouter())
        let events = try await orchestrator.run(TurnRequest(messages: [.user("go")])).collectAll()

        #expect(tool.calls == [arguments], "The model's arguments are untouched")
        #expect(tool.runContexts.first?.userEdits?.values == ["text": "my words"])
        #expect(tool.runContexts.first?.approvedSummary == "Add: my words", "The edited card is what was approved")
        #expect(presenter.requests.first?.summary == "Add: original")
        let told = events.compactMap { event -> String? in
            if case .toolFinished(let finished) = event { finished.result.content } else { nil }
        }
        #expect(told.first?.contains("edited_by_user") == true, "The model is told the user changed it")
    }

    // MARK: An edit must still be the card that was shown

    private func card(
        title: String = "Change Note", symbol: String = "pencil", action: ConfirmationAction = .change,
        note: String = "Contas", files: [String] = [], text: String
    ) -> ToolConfirmation {
        let field = ConfirmationForm.Field(key: "text", label: "Text", kind: .markdown, value: text)
        let form = ConfirmationForm(
            readOnly: [.init(label: "Note", value: note)], fields: [field],
            files: files.map { ConfirmationForm.File(id: $0, name: $0, size: 1, isRemovable: true) })
        return ToolConfirmation(
            summary: "Change: \(text)", title: title, symbol: symbol, action: action,
            details: ConfirmationDetails(form: form))
    }

    /// Runs a turn in which the user edits the text.
    ///
    /// The tool describes the call as `shown` before the edit and as
    /// `afterEdit` after it.
    private func editedRun(
        shown: ToolConfirmation, afterEdit: ToolConfirmation
    ) async throws -> (tool: FakeTool, told: String?) {
        let tool = FakeTool(
            name: "edit_note", parameters: parameters, effect: .write, alwaysAllowable: false,
            confirmation: { _, context in context.userEdits == nil ? shown : afterEdit })
        let presenter = RecordingConfirmationPresenter(
            answers: [.approveEdited(ConfirmationEdits(values: ["text": "mine"]), alwaysAllow: false)])
        let provider = MockProvider(
            capabilities: .mock(), responses: [.toolCall(name: tool.name, arguments: arguments), .text("Done.")])
        let orchestrator = Orchestrator(
            catalog: makeCatalog([tool]), providers: [provider], confirmations: presenter,
            alwaysAllow: NoAlwaysAllow(), router: OfferEverythingRouter())
        let events = try await orchestrator.run(TurnRequest(messages: [.user("go")])).collectAll()
        let told = events.compactMap { event -> String? in
            if case .toolFinished(let finished) = event { finished.result.content } else { nil }
        }.first
        return (tool, told)
    }

    @Test("an edit may change the text, never the target, the action or how destructive it is")
    func editMustMatchTheCardShown() async throws {
        let shown = card(text: "old")
        // Control: only the text differs.
        let same = try await editedRun(shown: shown, afterEdit: card(text: "mine"))
        #expect(same.tool.calls.count == 1 && same.told?.contains("edited_by_user") == true)

        let differing: [(String, ToolConfirmation)] = [
            ("title", card(title: "Remove from Note", text: "mine")),
            ("symbol", card(symbol: "trash", text: "mine")),
            ("action", card(action: .remove, text: "mine")),
            ("the note it targets", card(note: "Senhas", text: "mine")),
            ("a file", card(files: ["photo"], text: "mine")),
        ]
        for (what, after) in differing {
            let run = try await editedRun(shown: shown, afterEdit: after)
            #expect(run.tool.calls.isEmpty, "A changed \(what) still ran")
            #expect(run.told?.contains("no longer matches what they were shown") == true, "\(what)")
        }
        // The user may take a file off; that is a change they made, not one the tool did.
        let withFile = card(files: ["photo"], text: "old")
        let tool = FakeTool(
            name: "edit_note", parameters: parameters, effect: .write, alwaysAllowable: false,
            confirmation: { _, context in
                context.userEdits == nil ? withFile : self.card(files: [], text: "mine")
            })
        let presenter = RecordingConfirmationPresenter(
            answers: [
                .approveEdited(ConfirmationEdits(values: ["text": "mine"], removedFiles: ["photo"]), alwaysAllow: false)
            ])
        let provider = MockProvider(
            capabilities: .mock(), responses: [.toolCall(name: tool.name, arguments: arguments), .text("Done.")])
        let orchestrator = Orchestrator(
            catalog: makeCatalog([tool]), providers: [provider], confirmations: presenter,
            alwaysAllow: NoAlwaysAllow(), router: OfferEverythingRouter())
        _ = try await orchestrator.run(TurnRequest(messages: [.user("go")])).collectAll()
        #expect(tool.calls.count == 1)
    }

    @Test("a call that is destructive by its arguments stays so, and the request says so")
    func destructiveComesFromTheCard() async throws {
        let removing = card(title: "Remove from Note", symbol: "minus.circle", action: .remove, text: "x")
        let tool = FakeTool(
            name: "edit_note", parameters: parameters, effect: .write, alwaysAllowable: false,
            confirmation: { _, _ in removing })
        let presenter = RecordingConfirmationPresenter(answers: [.deny])
        try await run(tool, presenter: presenter)
        #expect(presenter.requests.first?.isDestructive == true, "A removal asks as a destructive action")
        #expect(presenter.requests.first?.action == .remove)
    }

    // MARK: Files are read only by an approved call

    @Test(
        "only a call the user approved can read the conversation's files, and only the ones it was shown",
        .spec("obsidian/a-file-is-readable-only-by-an-approved-call-in-its-own-conversation"),
        .spec("plugin-sdk/file-from-another-conversation"))
    func fileReaderBelongsToTheApprovedCall() async throws {
        let conversation = UUID()
        let reader = FakeConversationFiles()
        let mine = reader.add("mine.png", bytes: Data("MINE".utf8), to: conversation)
        let theirs = reader.add("theirs.png", bytes: Data("THEIRS".utf8), to: UUID())
        let unlisted = reader.add("unlisted.png", bytes: Data("UNLISTED".utf8), to: conversation)
        let context = ToolContext(conversationID: conversation, conversationFiles: [mine, theirs])

        func turn(_ tool: FakeTool, _ presenter: RecordingConfirmationPresenter) async throws {
            let provider = MockProvider(
                capabilities: .mock(), responses: [.toolCall(name: tool.name, arguments: arguments), .text("Done.")])
            let orchestrator = Orchestrator(
                catalog: makeCatalog([tool]), providers: [provider], confirmations: presenter,
                alwaysAllow: NoAlwaysAllow(), router: OfferEverythingRouter(), conversationFiles: reader)
            _ = try await orchestrator.run(TurnRequest(messages: [.user("go")], context: context)).collectAll()
        }
        let saver = FakeTool(
            name: "save_to_vault", parameters: parameters, effect: .write, summary: "Save", alwaysAllowable: false,
            usesAttachments: true)
        try await turn(saver, RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)]))
        #expect(saver.summaryContexts.first?.fileReader == nil, "Building the confirmation reads nothing")
        let approved = try #require(saver.runContexts.first?.fileReader)
        #expect(try await approved.file(mine.id, version: .original).data == Data("MINE".utf8))
        // `theirs` is described to the call, but the conversation holds no such file.
        await #expect(throws: ConversationFileError.notInConversation) {
            try await approved.file(theirs.id, version: .original)
        }
        // `unlisted` is in the conversation, but this call wasn't shown it.
        await #expect(throws: ConversationFileError.notInConversation) {
            try await approved.file(unlisted.id, version: .prepared)
        }

        let looker = FakeTool(name: "lookup", parameters: parameters, effect: .read)
        try await turn(looker, RecordingConfirmationPresenter())
        #expect(looker.runContexts.first?.fileReader == nil, "A read-only tool has no reader")
    }

    @Test("a card the tool can't build runs nothing and tells the model why")
    func unbuildableCard() async throws {
        struct Refused: LocalizedError { var errorDescription: String? { "To add, use add_to_note." } }
        let tool = FakeTool(
            name: "edit_note", parameters: parameters, effect: .write, alwaysAllowable: false,
            confirmation: { _, _ in throw Refused() })
        let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)])
        let provider = MockProvider(
            capabilities: .mock(), responses: [.toolCall(name: tool.name, arguments: arguments), .text("Done.")])
        let orchestrator = Orchestrator(
            catalog: makeCatalog([tool]), providers: [provider], confirmations: presenter,
            alwaysAllow: NoAlwaysAllow(), router: OfferEverythingRouter())
        let events = try await orchestrator.run(TurnRequest(messages: [.user("go")])).collectAll()

        #expect(tool.calls.isEmpty && presenter.requests.isEmpty, "Nothing was asked and nothing ran")
        let told = events.compactMap { event -> String? in
            if case .toolFinished(let finished) = event { finished.result.content } else { nil }
        }
        #expect(told.first?.contains("To add, use add_to_note.") == true)
    }

    @Test("the request tells the model the id of each file of the conversation when a tool uses them")
    func idsAreShownToTheModel() async throws {
        let store = FakeAttachmentStore()
        var earlier = ChatMessage.user("here is the passport")
        earlier.attachments = [store.addImage("passport.jpg")]
        var message = ChatMessage.user("save this")
        message.attachments = [store.addImage("IMG_1234.heic")]
        let provider = MockProvider(capabilities: .mock(supportsVision: true), responses: [.text("ok")])
        let tool = FakeTool(
            name: "save_to_vault", parameters: parameters, effect: .write, alwaysAllowable: false, usesAttachments: true
        )
        let orchestrator = Orchestrator(
            catalog: makeCatalog([tool]), providers: [provider], confirmations: RecordingConfirmationPresenter(),
            router: OfferEverythingRouter(), attachments: store)
        _ = try await orchestrator.run(TurnRequest(messages: [earlier, .assistant("Got it."), message])).collectAll()
        let texts = provider.requests.last?.messages.flatMap(\.parts).compactMap { part -> String? in
            if case .text(let text) = part { text } else { nil }
        }
        for (name, attachment) in [("IMG_1234.heic", message.attachments[0]), ("passport.jpg", earlier.attachments[0])]
        {
            let id = ToolAttachments.shortID(attachment.id)
            #expect(texts?.contains { $0.contains("Attachment id \(id)") && $0.contains(name) } == true, "\(name)")
        }
    }

    @Test(
        "the request to the model carries the prepared copy, never the original",
        .spec("chat-attachments/original-kept-prepared-copy-sent"))
    func modelGetsThePreparedCopy() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "orig-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileAttachmentStore(directory: directory)
        let photo = PreparedAttachment(
            filename: "IMG_1234.heic", typeIdentifier: "public.heic", kind: .image, data: Data("PREPARED".utf8),
            fileExtension: "jpg", original: Data("ORIGINAL-WITH-LOCATION".utf8), originalHasLocation: true)
        var message = ChatMessage.user("what is this?")
        message.attachments = [try await store.save(photo, in: UUID())]
        let provider = MockProvider(capabilities: .mock(supportsVision: true), responses: [.text("A photo.")])
        let orchestrator = Orchestrator(
            catalog: makeCatalog([FakeTool(name: "lookup")]), providers: [provider],
            confirmations: RecordingConfirmationPresenter(), router: OfferEverythingRouter(), attachments: store)
        _ = try await orchestrator.run(TurnRequest(messages: [message])).collectAll()

        let sent = provider.requests.flatMap(\.messages).flatMap(\.parts).compactMap { part -> Data? in
            if case .image(let image) = part { image.data } else { nil }
        }
        #expect(sent == [Data("PREPARED".utf8)])
    }
}
