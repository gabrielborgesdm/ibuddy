import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyServices
import IBuddyTestSupport
import SwiftUI
import Testing

@testable import IBuddyDesignSystem
@testable import IBuddyUI

/// Attachments after sending: how a sent message shows them, what opens, and what survives a relaunch.
///
/// And the ways in besides the menu: pasting and dropping.
@Suite("Sent attachments")
@MainActor
struct SentAttachmentScenarioTests {
    struct Rig {
        let directory: URL
        let files: FileAttachmentStore
        let stack: PersistenceStack
        let conversationID: UUID
        let composer: ComposerAttachmentsModel

        func cleanUp() { try? FileManager.default.removeItem(at: directory) }
    }

    private func rig(storeURL: URL? = nil, directory: URL? = nil) async throws -> Rig {
        let directory = directory ?? FileManager.default.temporaryDirectory.appending(path: "sent-\(UUID().uuidString)")
        let files = FileAttachmentStore(directory: directory)
        let stack = try PersistenceStack(storeURL: storeURL, attachments: files)
        let conversation = try await stack.conversations.createConversation()
        let routing = FakeRouting(
            snapshot(
                model: ModelChoice(providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-5"),
                statuses: [
                    providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true),
                    providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true),
                ]), store: stack.conversations)
        let picker = ModelPickerModel(conversationID: conversation.id, routing: routing, store: stack.conversations)
        await picker.refresh()
        let composer = ComposerAttachmentsModel(
            conversationID: conversation.id, store: files, preparer: FakePreparer(), picker: picker)
        return Rig(
            directory: directory, files: files, stack: stack, conversationID: conversation.id, composer: composer)
    }

    private func settled(_ composer: ComposerAttachmentsModel) async -> Bool {
        await eventually { !composer.drafts.isEmpty && composer.drafts.allSatisfy { $0.attachment != nil } }
    }

    private func pdf(named name: String = "lease.pdf", in rig: Rig) throws -> URL {
        let folder = rig.directory.appending(path: "in-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try Data("%PDF-1.4".utf8).write(to: url)
        return url
    }

    /// Sends the draft through a chat, and returns the sent message's attachments.
    private func send(_ text: String, in rig: Rig) throws -> [InputAttachment] {
        let chat = ChatModel(conversationID: rig.conversationID, runner: PreviewTurnRunner(), attachments: rig.composer)
        chat.draft = text
        chat.send()
        guard case .user(let sentText, let attachments) = try #require(chat.items.first).content else {
            Issue.record("The first item is the user's message")
            return []
        }
        #expect(sentText == text)
        return attachments
    }

    // MARK: Showing what was sent

    @Test(.spec("chat-attachments/thumbnail-in-the-conversation"))
    func thumbnailInTheConversation() async throws {
        let rig = try await rig()
        defer { rig.cleanUp() }
        rig.composer.add(imageData: AttachmentImages.png, from: .library)
        #expect(await settled(rig.composer))

        let sent = try send("what's in this screenshot?", in: rig)
        let loader = SentAttachmentLoader(store: rig.files)
        await loader.load(sent)

        let item = try #require(loader.items(for: sent).first)
        #expect(item.kind == .image && item.thumbnail != nil, "The message shows the photo's thumbnail")
        #expect(item.state == .ready)
    }

    @Test(.spec("chat-attachments/open-a-sent-file"))
    func openASentFile() async throws {
        let rig = try await rig()
        defer { rig.cleanUp() }
        rig.composer.add(files: [try pdf(in: rig)])
        #expect(await settled(rig.composer))
        let sent = try send("", in: rig)
        let loader = SentAttachmentLoader(store: rig.files)
        await loader.load(sent)

        let chip = try #require(loader.items(for: sent).first)
        #expect(chip.isOpenable, "Tapping the chip opens it")
        let url = try #require(loader.url(for: chip.id, in: sent), "A preview of the stored copy opens")
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(try Data(contentsOf: url) == Data("%PDF-1.4".utf8))
    }

    @Test(.spec("chat-attachments/stored-copy-is-missing"))
    func storedCopyIsMissing() async throws {
        let rig = try await rig()
        defer { rig.cleanUp() }
        rig.composer.add(files: [try pdf(in: rig)])
        #expect(await settled(rig.composer))
        let sent = try send("", in: rig)
        try FileManager.default.removeItem(at: rig.files.fileURL(for: try #require(sent.first)))

        let loader = SentAttachmentLoader(store: rig.files)
        await loader.load(sent)

        let chip = try #require(loader.items(for: sent).first)
        #expect(chip.state == .missing, "The chip says it is no longer available")
        #expect(loader.url(for: chip.id, in: sent) == nil && !chip.isOpenable, "Tapping it opens nothing")
        #expect(chip.spokenDescription == "lease.pdf, no longer available", "VoiceOver reads the name, then that")
    }

    @Test(.spec("chat-attachments/attachments-survive-relaunch"))
    func attachmentsSurviveRelaunch() async throws {
        let storeURL = FileManager.default.temporaryDirectory.appending(
            path: "relaunch-\(UUID().uuidString)/IBuddy.store")
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent()) }
        let before = try await rig(storeURL: storeURL)
        defer { before.cleanUp() }
        before.composer.add(imageData: AttachmentImages.png, from: .library)
        before.composer.add(files: [try pdf(in: before)])
        #expect(await eventually { before.composer.drafts.count == 2 })
        #expect(await settled(before.composer))
        let sent = before.composer.takeForSending()
        _ = try await before.stack.conversations.append(
            NewMessage(role: .user, content: "look", inputAttachments: sent), to: before.conversationID)

        // The app is relaunched: the store and the files are opened again.
        let files = FileAttachmentStore(directory: before.directory)
        let reopened = try PersistenceStack(storeURL: storeURL, attachments: files)
        let items = ChatItem.items(from: try await reopened.conversations.messages(in: before.conversationID))
        guard case .user(_, let attachments) = try #require(items.first).content else {
            Issue.record("The message is there")
            return
        }
        let loader = SentAttachmentLoader(store: files)
        await loader.load(attachments)
        let shown = loader.items(for: attachments)

        #expect(shown.map(\.kind) == [.image, .document], "The thumbnail and the chip, in order")
        #expect(shown.first?.thumbnail != nil)
        #expect(attachments.allSatisfy { loader.url(for: $0.id, in: attachments) != nil }, "Both still open")
    }

    @Test(.spec("chat/model-label-survives-relaunch"))
    func modelLabelSurvivesRelaunch() async throws {
        let storeURL = FileManager.default.temporaryDirectory.appending(path: "label-\(UUID().uuidString)/IBuddy.store")
        defer { try? FileManager.default.removeItem(at: storeURL.deletingLastPathComponent()) }
        var stack: PersistenceStack? = try PersistenceStack(storeURL: storeURL)
        let store = try #require(stack?.conversations)
        let conversation = try await store.createConversation()
        _ = try await store.append(NewMessage(role: .user, content: "hello"), to: conversation.id)
        let answer = try await store.append(
            NewMessage(role: .assistant, content: "Hi.", providerID: ProviderID.chatGPT.rawValue), to: conversation.id)
        try await store.update(answer.id, with: MessageUpdate(modelID: "gpt-6-luna", modelDisplayName: "GPT-6 Luna"))
        stack = nil

        let reopened = try PersistenceStack(storeURL: storeURL)
        let history = ChatItem.items(from: try await reopened.conversations.messages(in: conversation.id))
        let chat = ChatModel(conversationID: conversation.id, runner: PreviewTurnRunner(), history: history)

        let row = try #require(chat.items.last.flatMap { chat.answers[$0.id] })
        #expect(row.modelLabel == "GPT-6 Luna", "The answer's action row names the model")
    }

    // MARK: Leaving

    @Test(.spec("chat-attachments/new-conversation-with-only-a-draft-attachment"))
    func newConversationWithOnlyADraftAttachment() async throws {
        let rig = try await rig()
        defer { rig.cleanUp() }
        rig.composer.add(files: [try pdf(in: rig)])
        #expect(await settled(rig.composer))
        let copy = rig.files.fileURL(for: try #require(rig.composer.drafts.first?.attachment))

        // What the conversation screen does when it is left: drop the draft, then the conversation if it is empty.
        rig.composer.discardAll()
        try await rig.stack.conversations.deleteIfEmpty(rig.conversationID)

        #expect(try await rig.stack.conversations.conversations().isEmpty, "No empty conversation in history")
        #expect(await eventually { !FileManager.default.fileExists(atPath: copy.path) }, "No copy of the PDF")
    }

    // MARK: Pasting and dropping

    @Test(.spec("chat-attachments/paste-an-image-into-the-field"))
    func pasteAnImageIntoTheField() async throws {
        let rig = try await rig()
        defer { rig.cleanUp() }
        let composer = rig.composer.composerContent(addMenu: AnyView(EmptyView()))

        // The field's paste destination hands over the images.
        composer.onPasteImages?([AttachmentImages.png])

        #expect(rig.composer.drafts.map(\.name) == ["Pasted image"])
        #expect(rig.composer.drafts.first?.kind == .image, "An attachment, not text")
    }

    @Test(.spec("chat-attachments/paste-an-image-from-the-add-menu"))
    func pasteAnImageFromTheAddMenu() async throws {
        let rig = try await rig()
        defer { rig.cleanUp() }

        // The menu's Paste Image row is a system paste button: it hands over the images without a prompt.
        rig.composer.addPasted([AttachmentImages.png])

        #expect(rig.composer.drafts.map(\.name) == ["Pasted image"])
        #expect(await settled(rig.composer))
    }

    @Test(.spec("chat-attachments/drop-a-file-on-the-composer"))
    func dropAFileOnTheComposer() async throws {
        let rig = try await rig()
        defer { rig.cleanUp() }
        let composer = rig.composer.composerContent(addMenu: AnyView(EmptyView()))

        // A drop hands over a copy in a folder of its own in the temporary folder.
        let drop = try droppedCopy(of: try pdf(in: rig))
        let turnedDown = try droppedCopy(named: "talk.key")

        composer.onDropFiles?([drop, turnedDown])

        #expect(await settled(rig.composer))
        let chip = try #require(rig.composer.items().first)
        #expect(
            chip.name == "lease.pdf" && chip.kind == .document && chip.typeLabel == "PDF", "As if picked from Files")
        #expect(rig.composer.items().count == 1)
        #expect(
            await eventually { !FileManager.default.fileExists(atPath: drop.deletingLastPathComponent().path) },
            "The copy is deleted once it is read")
        #expect(
            await eventually { !FileManager.default.fileExists(atPath: turnedDown.deletingLastPathComponent().path) },
            "…and so is one that is turned down")
    }

    @Test(.spec("chat-attachments/drop-a-file-on-the-composer"))
    func copiesLeftByUnfinishedDropsAreSweptAtLaunch() throws {
        let temporary = FileManager.default.temporaryDirectory.appending(path: "sweep-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let left = temporary.appending(path: "drops-\(UUID().uuidString)")
        let other = temporary.appending(path: "keep-me")
        for folder in [left, other] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appending(path: "file.pdf"))
        }

        DroppedFiles.sweep(in: temporary)

        #expect(!FileManager.default.fileExists(atPath: left.path), "A drop's leftover copy is deleted")
        #expect(FileManager.default.fileExists(atPath: other.path), "Nothing else is touched")
    }

    @Test("deleting a dropped copy never touches a file that isn't one")
    func discardLeavesOtherFilesAlone() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "not-a-drop-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "lease.pdf")
        try Data("x".utf8).write(to: file)

        DroppedFiles.discard(file)

        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    /// A copy of `file`, or an empty file named `name`, where a drop puts it.
    private func droppedCopy(of file: URL? = nil, named name: String? = nil) throws -> URL {
        let folder = DroppedFiles.root.appending(path: "drops-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: name ?? file?.lastPathComponent ?? "file")
        if let file { try FileManager.default.copyItem(at: file, to: copy) } else { try Data("x".utf8).write(to: copy) }
        return copy
    }
}
