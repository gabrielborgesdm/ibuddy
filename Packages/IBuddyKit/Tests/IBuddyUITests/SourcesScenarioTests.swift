import Foundation
import IBuddyPluginSDK
import IBuddyServices
import Synchronization
import Testing

@testable import IBuddyUI

/// What the Sources screen says and does for a vault and the search model.
@Suite("Sources screen")
@MainActor
struct SourcesScenarioTests {  // swiftlint:disable:this type_body_length
    private final class Calls: Sendable {
        private struct Recorded {
            var starts: [Bool] = []
            var waits = 0
            var reindexed: [String] = []
            var downloaded: [String] = []
            var disconnected: [String] = []
        }

        private let state = Mutex(Recorded())
        var starts: [Bool] { state.withLock { $0.starts } }
        var waits: Int { state.withLock { $0.waits } }
        var disconnected: [String] { state.withLock { $0.disconnected } }
        var downloaded: [String] { state.withLock { $0.downloaded } }
        func start(_ cellular: Bool) { state.withLock { $0.starts.append(cellular) } }
        func wait() { state.withLock { $0.waits += 1 } }
        func disconnect(_ id: String) { state.withLock { $0.disconnected.append(id) } }
        func download(_ id: String) { state.withLock { $0.downloaded.append(id) } }
    }

    private struct Connector: SourceConnector {
        let calls: Calls
        /// What choosing a folder fails with, or `nil` to connect.
        var connectError: SourceConnectionError?
        /// What disconnecting also does, such as removing the source from a real index.
        var onDisconnect: (@Sendable (String) async throws -> Void)?
        let pluginID = "ibuddy.obsidian"
        let title = "Choose Vault Folder…"
        let hint = "Vaults are usually in iCloud Drive › Obsidian or On My iPhone › Obsidian"
        func connect(folder _: URL) async throws -> String {
            if let connectError { throw connectError }
            return "vault-1"
        }
        func disconnect(sourceID: String) async throws {
            calls.disconnect(sourceID)
            try await onDisconnect?(sourceID)
        }
        func reconnect(sourceID _: String, folder _: URL) async throws {}
    }

    private struct Controller: SourcesControlling {
        let calls: Calls
        var model: SearchModelState?
        var start = SearchModelAssets.Start.started
        var connectError: SourceConnectionError?
        var onDisconnect: (@Sendable (String) async throws -> Void)?

        func statusUpdates() -> AsyncStream<[SourceStatus]> { AsyncStream { $0.finish() } }
        func connectors() -> [any SourceConnector] {
            [Connector(calls: calls, connectError: connectError, onDisconnect: onDisconnect)]
        }
        func modelDownloadSize() async -> Int64 { 273_000_000 }
        func startModelDownload(allowCellular: Bool) async -> SearchModelAssets.Start {
            calls.start(allowCellular)
            return start
        }
        func waitForWiFi() async { calls.wait() }
        func cancelModelDownload() async {}
        func setCloudAllowed(_: Bool, sourceID _: String) async throws {}
        func reindex(sourceID _: String) async {}
        func modelState() async -> SearchModelState? { model }
        func downloadMissingFiles(sourceID: String) async { calls.download(sourceID) }
    }

    private func vault(
        phase: SourceStatus.Phase = .idle, done: Int = 0, total: Int = 0, model: SearchModelState = .ready,
        inCloud: Int = 0, unreadable: Int = 0, name: String = "Personal"
    ) -> SourceStatus {
        SourceStatus(
            id: "vault-1", name: name, ownerPluginID: "ibuddy.obsidian", phase: phase, filesDone: done,
            filesTotal: total,
            updatedAt: Date(), counts: ["markdown": 163, "pdf": 25, "image": 150], inCloud: inCloud,
            unreadable: (1...max(unreadable, 1)).prefix(unreadable).map {
                UnreadableFile(documentID: "Folder/File \($0).pdf", reason: "Couldn't be read")
            }, model: model)
    }

    /// A model that has connected a vault with `controller` answering for the search model.
    private func connected(
        _ calls: Calls, model: SearchModelState?, start: SearchModelAssets.Start = .started
    ) async -> SourcesModel {
        let controller = Controller(calls: calls, model: model, start: start)
        let sources = SourcesModel(controller: controller)
        await sources.observe()
        sources.chooseFolder(for: "ibuddy.obsidian")
        await sources.connect(folder: URL(fileURLWithPath: "/tmp/Personal"))
        return sources
    }

    // MARK: The search model

    @Test(
        "connecting the first source asks before downloading, and nothing is downloaded until Download",
        .spec("knowledge/download-asks-first"))
    func downloadAsksFirst() async throws {
        let calls = Calls()
        let sources = await connected(calls, model: .notDownloaded)

        #expect(sources.alert == .downloadModel(megabytes: 273))
        #expect(SourcesCopy.string("sources.alert.download.title") == "Download the search model?")
        #expect(
            String(format: SourcesCopy.string("sources.alert.download.message %lld"), 273)
                == "273 MB. Lets IBuddy find notes by meaning. Until then it matches words only.")
        #expect(SourcesCopy.string("sources.alert.download.accept") == "Download")
        #expect(SourcesCopy.string("sources.alert.download.decline") == "Not Now")
        #expect(calls.starts.isEmpty, "Nothing is downloaded yet")

        sources.answer(try #require(sources.alert), accepting: true)
        #expect(await eventually { calls.starts == [false] })
    }

    @Test(
        "Not Now downloads nothing, and the rows say the search is by words only", .spec("knowledge/download-declined"))
    func downloadDeclined() async throws {
        let calls = Calls()
        let sources = await connected(calls, model: .notDownloaded)

        sources.answer(try #require(sources.alert), accepting: false)

        // Declining starts no task, so there is nothing to wait for: it is decided when the call returns.
        #expect(sources.alert == nil && calls.starts.isEmpty)
        let status = vault(model: .notDownloaded)
        let note = try #require(SourcesCopy.notes(for: status).first)
        #expect(note.text == "Searching by words only: the search model isn't downloaded" && note.action == nil)
        let row = try #require(SourcesCopy.model(.notDownloaded, megabytes: 273))
        #expect(row.content.status == "Not downloaded. Searches match words only.")
        #expect(row.action == .downloadModel && SourcesCopy.title(of: .downloadModel) == "Download Search Model…")
    }

    @Test(
        "on cellular only it asks again, and Wait for Wi-Fi leaves the row waiting",
        .spec("knowledge/cellular-download-waits-for-permission"))
    func cellular() async throws {
        let calls = Calls()
        let sources = await connected(calls, model: .notDownloaded, start: .needsCellularConsent)
        sources.answer(try #require(sources.alert), accepting: true)
        #expect(await eventually { sources.alert == .useCellular(megabytes: 273) })

        #expect(
            String(format: SourcesCopy.string("sources.alert.cellular.title %lld"), 273)
                == "Download over cellular? 273 MB")
        #expect(SourcesCopy.string("sources.alert.cellular.accept") == "Use Cellular")
        #expect(SourcesCopy.string("sources.alert.cellular.decline") == "Wait for Wi-Fi")
        sources.answer(try #require(sources.alert), accepting: false)
        #expect(await eventually { calls.waits == 1 })
        #expect(SourcesCopy.model(.waitingForWiFi, megabytes: 273)?.content.status == "Waiting for Wi-Fi")
    }

    @Test(
        "a download that failed says so with Try Again, and room missing says how much it needs",
        .spec("knowledge/download-fails"), .spec("knowledge/not-enough-storage"))
    func failedRows() throws {
        let failed = try #require(SourcesCopy.model(.downloadFailed, megabytes: 273))
        #expect(failed.content.status == "Couldn't download the search model" && failed.action == .tryAgain)
        let storage = try #require(SourcesCopy.model(.noStorage, megabytes: 273))
        #expect(
            storage.content.status == "Not enough storage. The search model needs 273 MB" && storage.action == .tryAgain
        )
        #expect(SourcesCopy.title(of: .tryAgain) == "Try Again")
    }

    @Test(
        "a model that can't run says so, with no retry, and the vault's row says words only",
        .spec("knowledge/model-can-t-run"))
    func cannotRun() throws {
        let row = try #require(SourcesCopy.model(.cannotRun, megabytes: 273))
        #expect(row.content.status == "Can't run on this iPhone. Searches match words only." && row.action == nil)
        let note = try #require(SourcesCopy.notes(for: vault(model: .cannotRun)).first)
        #expect(note.text == "Searching by words only: the search model can't run on this iPhone" && note.action == nil)
    }

    @Test("the Search Model row follows the model's state", .spec("knowledge/search-model-status-in-sources"))
    func modelRow() throws {
        let missing = try #require(SourcesCopy.model(.notDownloaded, megabytes: 273))
        #expect(
            missing.content.status == "Not downloaded. Searches match words only." && missing.action == .downloadModel)
        let loading = try #require(SourcesCopy.model(.loading, megabytes: 273))
        #expect(loading.content.status == "Loading the search model…")
        let cannot = try #require(SourcesCopy.model(.cannotRun, megabytes: 273))
        #expect(cannot.content.status == "Can't run on this iPhone. Searches match words only." && cannot.action == nil)
    }

    @Test(
        "the footnote's Download Search Model asks in place, and downloading changes what it says",
        .spec("chat/footnote-when-the-model-isn-t-downloaded"))
    func footnoteDownloadsInPlace() async throws {
        let calls = Calls()
        let sources = SourcesModel(controller: Controller(calls: calls, model: .notDownloaded))
        await sources.observe()

        sources.performOnModel(.downloadModel)

        #expect(SourcesCopy.string("chat.wordsOnly.download") == "Download Search Model…")
        #expect(
            sources.alert == .downloadModel(megabytes: 273),
            "Asks \"Download the search model?\" without leaving the chat")
        sources.answer(try #require(sources.alert), accepting: true)
        #expect(await eventually { calls.starts == [false] })
        #expect(
            SourcesCopy.string("chat.wordsOnly.downloading")
                == "Downloading the search model. Answers will improve when it's ready.")
    }

    @Test(
        "a model already on the iPhone isn't offered again",
        .spec("knowledge/no-download-question-when-the-model-is-there"))
    func noQuestionWhenTheModelIsThere() async {
        let calls = Calls()

        let sources = await connected(calls, model: .ready)

        #expect(sources.alert == nil && calls.starts.isEmpty)
    }

    // MARK: The vault's row

    @Test("a vault being indexed shows its progress", .spec("knowledge/indexing-progress"))
    func indexingProgress() throws {
        let content = SourcesCopy.content(for: vault(phase: .indexing, done: 40, total: 338))

        #expect(content.status == "Indexing 40 of 338 files")
        #expect(content.progress == .determinate(done: 40, total: 338))
    }

    @Test("a vault that is up to date says when and what it holds", .spec("knowledge/up-to-date"))
    func upToDate() {
        let content = SourcesCopy.content(for: vault())

        #expect(content.status == "Updated just now · 163 notes, 25 PDFs, 150 images")
    }

    @Test("files still in iCloud get a Download button", .spec("knowledge/files-still-in-icloud"))
    func inICloud() async throws {
        let calls = Calls()
        let sources = SourcesModel(controller: Controller(calls: calls, model: .ready))
        let status = vault(inCloud: 12)

        let line = try #require(SourcesCopy.notes(for: status).first)
        #expect(line.text == "12 files are still in iCloud" && line.action == .downloadFiles)
        #expect(SourcesCopy.title(of: .downloadFiles) == "Download")
        sources.perform(.downloadFiles, on: status)
        #expect(await eventually { calls.downloaded == ["vault-1"] })
    }

    @Test("files that couldn't be read are listed with the reason", .spec("knowledge/files-that-couldn-t-be-read"))
    func unreadable() throws {
        let sources = SourcesModel(controller: Controller(calls: Calls(), model: .ready))
        let status = vault(unreadable: 3)

        let line = try #require(SourcesCopy.notes(for: status).first)
        #expect(line.text == "3 files couldn't be read" && line.action == .showUnreadable)
        sources.perform(.showUnreadable, on: status)
        #expect(
            sources.showingUnreadable?.unreadable.map(\.documentID) == [
                "Folder/File 1.pdf", "Folder/File 2.pdf", "Folder/File 3.pdf",
            ])
        #expect(sources.showingUnreadable?.unreadable.allSatisfy { !$0.reason.isEmpty } == true)
    }

    @Test("a folder that isn't a vault says so, and Choose Again opens the picker", .spec("obsidian/not-a-vault"))
    func notAVault() async throws {
        let calls = Calls()
        var controller = Controller(calls: calls, model: .ready)
        controller.connectError = SourceConnectionError(message: "This folder isn't an Obsidian vault")
        let sources = SourcesModel(controller: controller)
        await sources.observe()
        sources.chooseFolder(for: "ibuddy.obsidian")
        sources.isPickingFolder = false

        await sources.connect(folder: URL(fileURLWithPath: "/tmp/Plain"))

        #expect(sources.connectionError == "This folder isn't an Obsidian vault")
        #expect(sources.choices.isEmpty && sources.lastAttempt != nil, "What the view needs to offer Choose Again")
        #expect(SourcesCopy.title(of: .chooseAgain) == "Choose Again")
        #expect(sources.groups.allSatisfy { $0.sources.isEmpty }, "Nothing was connected")

        sources.chooseAgain()

        #expect(sources.isPickingFolder, "The picker is open again")
        #expect(sources.connectionError == nil, "The old error is gone")
    }

    @Test("a vault that can't be opened says so with Choose Again", .spec("obsidian/access-lost"))
    func accessLost() throws {
        let status = vault(phase: .needsAccess)

        #expect(SourcesCopy.content(for: status).status == "Can't open Personal")
        #expect(
            SourcesCopy.action(for: status) == .chooseAgain && SourcesCopy.title(of: .chooseAgain) == "Choose Again")
    }

    // MARK: Disconnecting

    /// A source with one note, for a real index.
    private actor OneNote: KnowledgeSource {
        nonisolated let id = "vault-1"
        nonisolated let name = "Personal"
        nonisolated let dataPolicy = DataPolicy.unrestricted
        nonisolated let trust = OutputTrust.untrusted
        private let stamp = DocumentStamp(id: "Trip.md", size: 30, modified: Date(timeIntervalSince1970: 1_700_000_000))

        func inventory() async throws -> [DocumentStamp] { [stamp] }
        func load(_ documentID: String) async throws -> SourceDocument {
            SourceDocument(
                id: documentID, title: "Trip", format: "markdown", modified: stamp.modified, contentHash: "1",
                metadata: [:], headerKeys: [],
                blocks: [Block(kind: .paragraph, text: "The return flight is on 14 March.")])
        }
    }

    @Test(
        "Disconnect asks first, and Cancel leaves the vault connected with its index",
        .spec("knowledge/disconnect-cancelled"))
    func disconnectCancelled() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "sources-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = KnowledgeEngine(directory: directory)
        let index = engine.index(for: "ibuddy.obsidian")
        try await index.register(OneNote())
        await engine.waitForIdle()
        #expect(try await index.search(SearchRequest(query: "flight")).hits.isEmpty == false, "Control: it is indexed")

        let calls = Calls()
        var controller = Controller(calls: calls, model: .ready)
        controller.onDisconnect = { try await index.unregister(sourceID: $0) }
        let sources = SourcesModel(controller: controller, statuses: [vault()])
        await sources.observe()
        sources.confirmation = .disconnect(sourceID: "vault-1")
        #expect(SourcesView.confirmationTitle(sources.confirmation, name: "Personal") == "Disconnect Personal?")
        #expect(
            SourcesView.confirmationMessage(.disconnect(sourceID: "vault-1"))
                == "The search index on this iPhone is deleted. Your notes aren't changed.")
        #expect(SourcesView.confirmationButton(.disconnect(sourceID: "vault-1")) == "Disconnect")

        // The dialog's Cancel: what its binding does when the dialog goes away without an answer.
        sources.cancelConfirmation()
        await engine.waitForIdle()

        #expect(sources.confirmation == nil)
        #expect(calls.disconnected.isEmpty, "Nothing was disconnected")
        #expect(
            try await index.search(SearchRequest(query: "flight")).hits.isEmpty == false,
            "The index still returns the note")
        #expect(await engine.statuses().map(\.id) == ["vault-1"], "Still connected")

        // Confirming does disconnect it, and its index goes: the same index, now empty.
        sources.confirm(.disconnect(sourceID: "vault-1"))
        #expect(await eventually { calls.disconnected == ["vault-1"] })
    }

    @Test("confirming Disconnect disconnects the vault", .spec("knowledge/disconnect-deletes-the-index"))
    func disconnectConfirmed() async throws {
        let calls = Calls()
        let sources = SourcesModel(controller: Controller(calls: calls, model: .ready), statuses: [vault()])

        sources.confirm(.disconnect(sourceID: "vault-1"))

        #expect(await eventually { calls.disconnected == ["vault-1"] })
    }

    @Test(
        "a new vault shows the switch for ChatGPT on, with its footer", .spec("obsidian/cloud-switch-after-connecting"))
    func cloudSwitch() {
        #expect(vault().cloudAllowed, "A vault is allowed for ChatGPT when it is connected")
        #expect(SourcesCopy.string("sources.cloud.title") == "Allow ChatGPT (OpenAI) to read this vault")
        #expect(
            SourcesCopy.string("sources.cloud.footer")
                == "When ChatGPT answers, the notes it reads are sent to OpenAI. Turning this off doesn't recall what was already sent."
        )
    }
}
