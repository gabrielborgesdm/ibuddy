import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyProviders
import IBuddyServices
import IBuddyTestSupport
import Synchronization
import Testing

@testable import IBuddyPluginObsidian

/// A flag a test flips while the engine runs.
private final class Flag: Sendable {
    private let value: Mutex<Bool>
    init(_ initial: Bool) { value = Mutex(initial) }
    var isSet: Bool { value.withLock { $0 } }
    func set(_ new: Bool) { value.withLock { $0 = new } }
}

@Suite("Obsidian: connecting, restoring and approving")
struct ConnectionAndApprovalTests {
    // MARK: Restoring

    /// The same plugin, storage and folder access as `fixture`, over an engine that can't open its index yet.
    private func lockedPlugin(
        of fixture: VaultFixture, unlocked: Flag
    ) throws -> (plugin: ObsidianPlugin, connector: any SourceConnector) {
        let engine = KnowledgeEngine(
            directory: fixture.base.appending(path: "locked-engine"), isProtectedDataAvailable: { unlocked.isSet })
        let context = TestPluginContext(
            pluginID: ObsidianPlugin.manifest.id, storage: fixture.context.storage,
            knowledge: engine.index(for: ObsidianPlugin.manifest.id), files: fixture.context.files)
        let plugin = ObsidianPlugin(context: context)
        return (plugin, try #require(plugin.sourceConnectors().first))
    }

    @Test("a vault that failed to register sends nothing to the cloud, and restoring again fixes it")
    func failedRegistrationIsNotForTheCloud() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let unlocked = Flag(false)
        let (plugin, connector) = try lockedPlugin(of: fixture, unlocked: unlocked)

        #expect(await connector.restore() == false, "The index can't be opened before the first unlock")
        let arguments: [String: JSONValue] = ["path": .string("Finance/Contas mensais.md")]
        let search = try #require(await plugin.tools().first { $0.name == "search_notes" })
        let read = try #require(await plugin.tools().first { $0.name == "read_note" })
        let read1 = try await read.run(.object(arguments), ToolContext())
        let search1 = try await search.run(.object(["query": .string("rent")]), ToolContext())
        #expect(read1.cloudAllowed == false, "The note was read, but the vault has no source and so no policy")
        #expect(search1.cloudAllowed == false)

        unlocked.set(true)
        #expect(await connector.restore() == true)
        #expect(try await read.run(.object(arguments), ToolContext()).cloudAllowed == nil)
    }

    @Test(
        "the write tools' results and errors stay on the iPhone while a vault is not registered",
        .spec("security/writes-to-an-unregistered-vault-stay-on-the-device"))
    func writesToAnUnregisteredVaultStayOnTheDevice() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let unlocked = Flag(false)
        let (plugin, connector) = try lockedPlugin(of: fixture, unlocked: unlocked)
        #expect(await connector.restore() == false)
        let tools = await plugin.tools()
        let add = try #require(tools.first { $0.name == "add_to_note" })
        let edit = try #require(tools.first { $0.name == "edit_note" })
        let save = try #require(tools.first { $0.name == "save_to_vault" })
        let addCall: JSONValue = .object(["note": .string("Senhas"), "text": .string("- nova: 123")])
        let editCall: JSONValue = .object([
            "path": .string("Finance/Contas mensais.md"), "find": .string("- [ ] Unimed - 14"),
            "replace": .string("- [x] Unimed - 14"),
        ])
        let context = WriteToolTests.context

        // An approved write that works.
        let added = try await add.run(
            addCall, context.approving(try await add.confirmation(for: addCall, context: context)?.summary))
        let edited = try await edit.run(
            editCall, context.approving(try await edit.confirmation(for: editCall, context: context)?.summary))
        // Calls that end in an error: not approved, and a file that isn't there.
        let refused = try await add.run(addCall, context)
        let noFile = try await save.run(.object(["attachment": .string("x"), "note": .string("Senhas")]), context)

        for (name, output) in [("add", added), ("edit", edited), ("add refused", refused), ("save error", noFile)] {
            #expect(output.cloudAllowed == false, "\(name): \(output.jsonText)")
        }
        #expect(added.isError == false && edited.isError == false, "The writes themselves worked")
        #expect(refused.isError && noFile.isError)

        // Once the vault is registered, a write says nothing about restricting it.
        unlocked.set(true)
        #expect(await connector.restore() == true)
        let again = try await add.run(
            addCall, context.approving(try await add.confirmation(for: addCall, context: context)?.summary))
        #expect(again.cloudAllowed == nil, "\(again.jsonText)")
    }

    // MARK: Connecting

    @Test(
        "a folder that can't be opened says so, and isn't called not-a-vault",
        .spec("obsidian/folder-that-can-t-be-opened"))
    func cannotOpenIsNotNotAVault() async throws {
        let fixture = try await VaultFixture.make(connect: false)
        let locked = fixture.base.appending(path: "Locked")
        try FileManager.default.createDirectory(
            at: locked.appending(path: ".obsidian"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        let error = try await #require(throws: SourceConnectionError.self) {
            _ = try await fixture.connector.connect(folder: locked)
        }
        #expect(error.message == "IBuddy can't open this folder.", "\(error.message)")
        #expect(await fixture.context.knowledge.sourceIDs().isEmpty)
        #expect(await fixture.context.files.grantedFolderIDs().isEmpty)

        // The control: an ordinary folder without .obsidian still says it isn't a vault.
        let plain = fixture.base.appending(path: "Plain")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
        let plainError = try await #require(throws: SourceConnectionError.self) {
            _ = try await fixture.connector.connect(folder: plain)
        }
        #expect(plainError.message == "This folder isn't an Obsidian vault")
    }

    @Test("choosing another folder for a connected vault that fails keeps the vault as it was")
    func failedReconnectKeepsTheVault() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let id = try #require(await fixture.context.knowledge.sourceIDs().first)
        let plain = fixture.base.appending(path: "Plain")
        try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)

        await #expect(throws: SourceConnectionError.self) {
            try await fixture.connector.reconnect(sourceID: id, folder: plain)
        }

        #expect(await fixture.context.knowledge.sourceIDs() == [id], "Still connected")
        #expect(await fixture.context.files.grantedFolderIDs() == [id])
        let output = try await fixture.run("read_note", ["path": .string("Finance/Contas mensais.md")])
        #expect(output.errorText == nil, "The old folder still opens: \(output.errorText ?? "")")
        #expect(output.jsonText.contains("Unimed"))
    }

    // MARK: Through the agent

    /// Runs a turn in which the model calls `add_to_note` for a note that doesn't exist yet. `beforeAnswer` runs
    /// while the user is looking at the question.
    private func addTurn(
        on fixture: VaultFixture, beforeAnswer: @escaping @Sendable () throws -> Void
    ) async throws -> (events: [TurnEvent], presenter: RecordingConfirmationPresenter) {
        let presenter = RecordingConfirmationPresenter(answers: [.approve(alwaysAllow: false)]) { try? beforeAnswer() }
        let provider = MockProvider(responses: [
            .toolCall(
                name: "add_to_note", arguments: .object(["note": .string("Fresh idea"), "text": .string("- mine")])),
            .text("Done."),
        ])
        let context = fixture.context
        let catalog = PluginCatalog(
            registrations: [PluginRegistration(ObsidianPlugin.self)], makeContext: { _, _ in context })
        let orchestrator = Orchestrator(
            catalog: catalog, provider: provider, confirmations: presenter, router: OfferEverythingRouter())
        var events: [TurnEvent] = []
        for try await event in await orchestrator.run(
            TurnRequest(messages: [.user("note it")], context: WriteToolTests.context))
        {
            events.append(event)
        }
        return (events, presenter)
    }

    private func toolRun(_ events: [TurnEvent]) -> ToolRun? {
        events.compactMap { event -> ToolRun? in
            if case .toolFinished(let run) = event { run } else { nil }
        }.first
    }

    @Test("what the user approved is what is written, and a note that changed meanwhile is not touched")
    func approvalIsTiedToTheSummary() async throws {
        // Control: nothing changes while the user decides.
        let calm = try await WriteToolTests.openCopy()
        let (events, presenter) = try await addTurn(on: calm) {}
        #expect(presenter.requests.first?.summary == "Create the note Fresh idea with: “- mine”")
        #expect(toolRun(events)?.result.isError == false)
        #expect(try WriteToolTests.text(calm, "Fresh idea.md").contains("- mine"))

        // The note appears in Obsidian after the question was shown.
        let busy = try await WriteToolTests.openCopy()
        let target = busy.root.appending(path: "Fresh idea.md")
        let (changedEvents, _) = try await addTurn(on: busy) {
            try Data("# Written in Obsidian\n".utf8).write(to: target)
        }
        let run = try #require(toolRun(changedEvents))
        #expect(run.result.isError)
        #expect(run.result.content.contains("The note changed in Obsidian. Nothing was written."))
        #expect(try String(contentsOf: target, encoding: .utf8) == "# Written in Obsidian\n")
    }

    /// Runs a turn in which the model asks to tick a bill, the user edits the text and approves, and `beforeAnswer`
    /// runs while they look at the card.
    private func editTurn(
        on fixture: VaultFixture, edited text: String, beforeAnswer: @escaping @Sendable () throws -> Void
    ) async throws -> (run: ToolRun?, presenter: RecordingConfirmationPresenter) {
        let presenter = RecordingConfirmationPresenter(
            answers: [.approveEdited(ConfirmationEdits(values: ["text": text]), alwaysAllow: false)]
        ) { try? beforeAnswer() }
        let provider = MockProvider(responses: [
            .toolCall(
                name: "edit_note",
                arguments: .object([
                    "path": .string("Finance/Contas mensais.md"), "find": .string("- [ ] Unimed - 14"),
                    "replace": .string("- [x] Unimed - 14"),
                ])),
            .text("Done."),
        ])
        let context = fixture.context
        let catalog = PluginCatalog(
            registrations: [PluginRegistration(ObsidianPlugin.self)], makeContext: { _, _ in context })
        let orchestrator = Orchestrator(
            catalog: catalog, provider: provider, confirmations: presenter, router: OfferEverythingRouter())
        var events: [TurnEvent] = []
        for try await event in await orchestrator.run(
            TurnRequest(messages: [.user("mark Unimed as paid")], context: WriteToolTests.context))
        {
            events.append(event)
        }
        return (toolRun(events), presenter)
    }

    @Test(
        "an edited approval still has to be the card the user was shown",
        .spec("obsidian/edited-approval-must-match-what-was-shown"))
    func editedApprovalMatchesWhatWasShown() async throws {
        // Control: the user's text is what is written.
        let calm = try await WriteToolTests.openCopy()
        let (ran, _) = try await editTurn(on: calm, edited: "- [x] Unimed - 14 (paid)") {}
        #expect(ran?.result.isError == false)
        #expect(try WriteToolTests.text(calm, "Finance/Contas mensais.md").contains("- [x] Unimed - 14 (paid)"))

        // The note is moved while the user edits: nothing is written, anywhere.
        let moved = try await WriteToolTests.openCopy()
        let old = moved.root.appending(path: "Finance/Contas mensais.md")
        let new = moved.root.appending(path: "Finance/Archived bills.md")
        let (movedRun, _) = try await editTurn(on: moved, edited: "- [x] Unimed - 14 (paid)") {
            try FileManager.default.moveItem(at: old, to: new)
        }
        #expect(movedRun?.result.isError == true && movedRun?.didRun == false)
        #expect(try String(contentsOf: new, encoding: .utf8).contains("- [ ] Unimed - 14"))
        #expect(!FileManager.default.fileExists(atPath: old.path))

        // The note is deleted while the user edits.
        let deleted = try await WriteToolTests.openCopy()
        let (deletedRun, _) = try await editTurn(on: deleted, edited: "- [x] Unimed - 14 (paid)") {
            try FileManager.default.removeItem(at: deleted.root.appending(path: "Finance/Contas mensais.md"))
        }
        #expect(deletedRun?.result.isError == true && deletedRun?.didRun == false)
        #expect(!FileManager.default.fileExists(atPath: deleted.root.appending(path: "Finance/Contas mensais.md").path))

        // An edit that would turn the change into a removal isn't what the user saw: it asked "Change", not "Remove".
        let removal = try await WriteToolTests.openCopy()
        let before = try WriteToolTests.fingerprint(removal.root)
        let (removalRun, _) = try await editTurn(on: removal, edited: "") {}
        #expect(removalRun?.result.isError == true && removalRun?.didRun == false)
        #expect(try WriteToolTests.fingerprint(removal.root) == before)
    }

    // MARK: The source contract

    @Test("an Obsidian vault follows the knowledge source contract", .disabled(if: isCI, "Its scanned PDF needs OCR"))
    func sourceContract() async throws {
        let fixture = try await WriteToolTests.openCopy()
        let id = try #require(await fixture.context.knowledge.sourceIDs().first)
        let vault = ObsidianVault(sourceID: id, name: "Personal", files: fixture.context.files)
        await KnowledgeSourceContract.verify(ObsidianSource(vault: vault), minimumDocuments: 5)
    }
}

/// Security invariant: a note that must stay on the iPhone is never offered to, or sent to, a cloud model after the
/// on-device model declines the request.
@Suite("Obsidian: a declined turn over notes that stay on the iPhone")
struct DeclinedPrivateNotesTests {
    private enum Vault { case unregistered, cloudSwitchOff, cloudAllowed }

    private struct Rig {
        /// Kept so the vault's folder lives as long as the turn.
        let fixture: VaultFixture
        let runner: ConversationTurnRunner
        let stack: PersistenceStack
        let local: MockProvider
        let cloud: MockProvider
        let conversationID: UUID
    }

    private func rig(_ vault: Vault) async throws -> Rig {
        let fixture = try await WriteToolTests.openCopy()
        var registration = PluginRegistration(ObsidianPlugin.self)
        var context: any PluginContext = fixture.context
        var ownedSources: (any OwnedSourceProviding)? = fixture.engine
        switch vault {
        case .unregistered:
            // The engine can't open its index, so the vault never registers: it has no data policy of its own.
            let engine = KnowledgeEngine(
                directory: fixture.base.appending(path: "locked-engine"), isProtectedDataAvailable: { false })
            let locked = TestPluginContext(
                pluginID: ObsidianPlugin.manifest.id, storage: fixture.context.storage,
                knowledge: engine.index(for: ObsidianPlugin.manifest.id), files: fixture.context.files)
            let plugin = ObsidianPlugin(context: locked)
            #expect(await plugin.sourceConnectors().first?.restore() == false)
            registration = PluginRegistration(manifest: ObsidianPlugin.manifest, make: { _ in plugin })
            context = locked
            ownedSources = engine
        case .cloudSwitchOff:
            let id = try #require(await fixture.context.knowledge.sourceIDs().first)
            try await fixture.engine.setCloudAllowed(false, sourceID: id)
        case .cloudAllowed:
            break
        }
        let pluginContext = context
        let catalog = PluginCatalog(registrations: [registration], makeContext: { _, _ in pluginContext })
        let local = MockProvider(
            id: "local", displayName: "On-device", capabilities: .mock(isOnDevice: true),
            responses: [
                .toolCall(name: "read_note", arguments: .object(["path": .string("Finance/Contas mensais.md")])),
                .failure(.declined),
            ])
        let cloud = MockProvider(
            id: "cloud", displayName: "ChatGPT", capabilities: .mock(isOnDevice: false),
            responses: [.text("never"), .text("never")])
        let routing = RoutingConfiguration(mode: .userDefault, defaultProviderID: "local")
        let orchestrator = Orchestrator(
            catalog: catalog, providers: [local, cloud], confirmations: RecordingConfirmationPresenter(),
            routing: { routing }, router: OfferEverythingRouter(), ownedSources: ownedSources)
        let stack = try PersistenceStack(storeURL: nil)
        let conversation = try await stack.conversations.createConversation()
        return Rig(
            fixture: fixture, runner: ConversationTurnRunner(store: stack.conversations, orchestrator: orchestrator),
            stack: stack,
            local: local, cloud: cloud, conversationID: conversation.id)
    }

    /// The stop a turn ended with.
    private func stop(of stream: AsyncThrowingStream<TurnEvent, any Error>) async throws -> ProviderStop? {
        var stop: ProviderStop?
        for try await event in stream {
            if case .finished(.providerStopped(let found, _)) = event { stop = found }
        }
        return stop
    }

    private func declined(_ vault: Vault) async throws -> (Rig, ProviderStop) {
        let rig = try await rig(vault)
        let found = try await stop(
            of: rig.runner.run(TurnInput(conversationID: rig.conversationID, text: "What is my rent?")))
        return (rig, try #require(found))
    }

    @Test(
        "a decline after reading a note from a vault the engine doesn't know offers no cloud model",
        .spec("security/a-declined-turn-over-private-notes-offers-no-cloud-model"))
    func unregisteredVault() async throws {
        let (rig, stop) = try await declined(.unregistered)

        #expect(stop.reason == .declined)
        #expect(stop.offer == nil, "The note stays on the iPhone, so ChatGPT isn't offered")
        try await expectNothingReachesTheCloud(rig)
    }

    @Test(
        "a decline after reading a note from a vault whose cloud switch is off offers no cloud model",
        .spec("security/a-declined-turn-over-private-notes-offers-no-cloud-model"))
    func cloudSwitchOff() async throws {
        let (rig, stop) = try await declined(.cloudSwitchOff)

        #expect(stop.reason == .declined)
        #expect(stop.offer == nil)
        try await expectNothingReachesTheCloud(rig)
    }

    @Test("control: a vault that ChatGPT may read is offered to ChatGPT after a decline")
    func allowedVaultIsOffered() async throws {
        let (_, stop) = try await declined(.cloudAllowed)

        #expect(stop.reason == .declined)
        #expect(stop.offer?.id == "cloud")
    }

    /// Forcing ChatGPT anyway (the card's answer button, or after signing in) is refused, and nothing is sent.
    private func expectNothingReachesTheCloud(_ rig: Rig) async throws {
        let forced = try await stop(
            of: rig.runner.resume(
                rig.conversationID, surface: .app, deadline: nil, confirmations: nil, provider: "cloud"))

        #expect(forced?.reason == .dataMustStayOnDevice)
        #expect(rig.cloud.requests.isEmpty, "Nothing was sent to ChatGPT")
    }
}
