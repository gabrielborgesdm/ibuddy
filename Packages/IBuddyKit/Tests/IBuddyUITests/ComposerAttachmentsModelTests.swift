import CoreGraphics
import Foundation
import IBuddyAgent
import IBuddyCore
import IBuddyPluginSDK
import IBuddyServices
import IBuddyTestSupport
import ImageIO
import SwiftUI
import Synchronization
import Testing
import UniformTypeIdentifiers

@testable import IBuddyDesignSystem
@testable import IBuddyUI

@Suite("ComposerAttachmentsModel")
@MainActor
struct ComposerAttachmentsModelTests {
    struct Rig {
        let stack: PersistenceStack
        let directory: URL
        let routing: FakeRouting
        let preparer: FakePreparer
        let picker: ModelPickerModel
        let composer: ComposerAttachmentsModel
        let conversationID: UUID
    }

    static let device = ModelChoice(providerID: ProviderID.appleOnDevice.rawValue)

    func rig(
        model: ModelChoice = Self.device,
        statuses: [ProviderStatus]? = nil, mode: RoutingMode = .userDefault, staysOnDevice: Bool = false,
        preparer: FakePreparer = FakePreparer(), camera: (any PermissionsBroker)? = nil
    ) async throws -> Rig {
        let directory = FileManager.default.temporaryDirectory.appending(path: "composer-\(UUID().uuidString)")
        let files = FileAttachmentStore(directory: directory)
        let stack = try PersistenceStack(storeURL: nil, attachments: files)
        let conversation = try await stack.conversations.createConversation()
        let statuses =
            statuses ?? [
                providerStatus(.appleOnDevice, "Apple Intelligence", onDevice: true),
                providerStatus(.chatGPT, "ChatGPT", onDevice: false, vision: true),
            ]
        let routing = FakeRouting(
            snapshot(model: model, statuses: statuses, mode: mode, staysOnDevice: staysOnDevice),
            store: stack.conversations)
        let picker = ModelPickerModel(
            conversationID: conversation.id, routing: routing, store: stack.conversations)
        await picker.refresh()
        let composer = ComposerAttachmentsModel(
            conversationID: conversation.id, store: files, preparer: preparer, picker: picker, camera: camera)
        return Rig(
            stack: stack, directory: directory, routing: routing, preparer: preparer, picker: picker,
            composer: composer, conversationID: conversation.id)
    }

    func file(_ name: String, bytes: Int = 10, in directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: name)
        try Data(repeating: 65, count: bytes).write(to: url)
        return url
    }

    /// What the composer is given, as the chat screen builds it: the send control reads it.
    func shown(_ composer: ComposerAttachmentsModel) -> ComposerAttachments {
        composer.composerContent(addMenu: AnyView(EmptyView()))
    }

    /// Whether the send control is enabled with nothing typed.
    func canSendWithoutText(_ composer: ComposerAttachmentsModel) -> Bool {
        Composer.canSend(text: "", dictation: nil, attachments: shown(composer))
    }

    func settled(_ composer: ComposerAttachmentsModel) async -> Bool {
        await eventually { composer.drafts.allSatisfy { if case .preparing = $0.state { false } else { true } } }
    }

    // MARK: Adding and removing

    @Test(.spec("chat-attachments/attach-a-photo"))
    func attachAPhoto() async throws {
        let rig = try await rig(model: ModelChoice(providerID: ProviderID.chatGPT.rawValue, modelID: "gpt-5"))
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        #expect(!canSendWithoutText(rig.composer), "Nothing to send yet")

        rig.composer.add(imageData: AttachmentImages.png, from: .library)

        #expect(await settled(rig.composer))
        let item = try #require(rig.composer.items().first)
        #expect(item.kind == .image && item.thumbnail != nil, "A thumbnail shows above the field")
        #expect(shown(rig.composer).items.count == 1, "…in the tray, where each item has a remove control")
        #expect(canSendWithoutText(rig.composer), "Send is enabled with the field empty")
    }

    @Test(.spec("chat-attachments/picking-is-cancelled"))
    func pickingIsCancelled() async throws {
        let rig = try await rig()
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        let chat = ChatModel(conversationID: rig.conversationID, runner: PreviewTurnRunner(), attachments: rig.composer)
        chat.draft = "about this lease"

        // Files reports a cancel as an error.
        rig.composer.addFromFiles(.failure(CocoaError(.userCancelled)))

        #expect(rig.composer.drafts.isEmpty, "Nothing is attached")
        #expect(rig.composer.notice == nil)
        #expect(chat.draft == "about this lease", "The draft text is unchanged")
    }

    @Test(.spec("chat-attachments/attachments-without-a-file-name-are-named"))
    func unnamedAttachmentsAreNamed() async throws {
        let rig = try await rig()
        defer { try? FileManager.default.removeItem(at: rig.directory) }

        rig.composer.add(imageData: Data([1]), from: .library)
        rig.composer.add(imageData: Data([2]), from: .library)
        rig.composer.add(imageData: Data([3]), from: .camera)
        rig.composer.add(imageData: Data([4]), from: .pasted)

        #expect(rig.composer.drafts.map(\.name) == ["Photo 1", "Photo 2", "Camera photo", "Pasted image"])
        #expect(await settled(rig.composer))
        #expect(rig.composer.items().map(\.name) == ["Photo 1", "Photo 2", "Camera photo", "Pasted image"])
        // VoiceOver reads each name, and offers Remove on each attachment in the draft but not on a sent one.
        let item = try #require(rig.composer.items().first)
        #expect(item.spokenDescription.contains("Photo 1"))
        let tray = shown(rig.composer)
        let inDraft = AttachmentAccessibility(item: item, onRemove: { tray.onRemove(item.id) }, onOpen: nil)
        #expect(inDraft.actionNames == ["Remove"])
        #expect(AttachmentAccessibility(item: item, onRemove: nil, onOpen: {}).actionNames.isEmpty)
    }

    @Test(.spec("chat-attachments/attach-a-file-from-files"))
    func attachAFile() async throws {
        let rig = try await rig()
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        let pdf = try file("lease.pdf", bytes: 2_300_000, in: rig.directory.appending(path: "in"))

        rig.composer.add(files: [pdf])

        #expect(await settled(rig.composer))
        let item = try #require(rig.composer.items().first)
        #expect(item.name == "lease.pdf" && item.kind == .document && item.typeLabel == "PDF")
        #expect(item.sizeText?.contains("MB") == true)
    }

    @Test(.spec("chat-attachments/unsupported-file-type"))
    func unsupportedFileType() async throws {
        let rig = try await rig()
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        let keynote = try file("talk.key", in: rig.directory.appending(path: "in"))

        rig.composer.add(files: [keynote])

        #expect(rig.composer.drafts.isEmpty)
        #expect(rig.composer.notice?.message == "This file type can't be attached yet.")
    }

    @Test(.spec("chat-attachments/file-too-large"))
    func fileTooLarge() async throws {
        let rig = try await rig()
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        let big = try file("big.pdf", bytes: 26 * 1_024 * 1_024, in: rig.directory.appending(path: "in"))

        rig.composer.add(files: [big])

        #expect(rig.composer.drafts.isEmpty)
        #expect(rig.composer.notice?.message == "Files can be at most 25 MB.")
    }

    @Test(.spec("chat-attachments/too-many-attachments"))
    func tooManyAttachments() async throws {
        let rig = try await rig()
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        for number in 0..<10 { rig.composer.add(imageData: Data([UInt8(number)]), from: .library) }
        #expect(rig.composer.remaining == 0)

        rig.composer.add(imageData: Data([99]), from: .pasted)

        #expect(rig.composer.drafts.count == 10)
        #expect(rig.composer.notice?.message == "A message can have at most 10 attachments.")
    }

    @Test(.spec("chat-attachments/photo-picker-stops-at-the-limit"))
    func photoPickerStopsAtTheLimit() async throws {
        let rig = try await rig()
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        for number in 0..<8 { rig.composer.add(imageData: Data([UInt8(number)]), from: .library) }
        #expect(rig.composer.remaining == 2, "The picker is given room for two")
        rig.composer.add(imageData: Data([8]), from: .library)
        rig.composer.add(imageData: Data([9]), from: .library)
        #expect(!rig.composer.canAddMore, "At ten, the + menu's rows are turned off")
    }

    @Test(.spec("chat-attachments/remove-an-attachment-before-sending"))
    func removeBeforeSending() async throws {
        let rig = try await rig()
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        rig.composer.add(imageData: Data([1]), from: .library)
        rig.composer.add(imageData: Data([2]), from: .library)
        #expect(await settled(rig.composer))
        let first = try #require(rig.composer.drafts.first)
        let firstFile = try #require(first.attachment)

        rig.composer.remove(first.id)

        #expect(rig.composer.drafts.count == 1)
        let sent = rig.composer.takeForSending()
        #expect(sent.count == 1 && sent[0].filename == "Photo 2", "Only the second is sent")
        let url = FileAttachmentStore(directory: rig.directory).fileURL(for: firstFile)
        #expect(await eventually { !FileManager.default.fileExists(atPath: url.path) }, "The removed copy is deleted")
    }

    @Test(.spec("chat-attachments/send-waits-for-preparation"))
    func sendWaitsForPreparation() async throws {
        let rig = try await rig(preparer: FakePreparer(.waits))
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        let pdf = try file("lease.pdf", in: rig.directory.appending(path: "in"))

        rig.composer.add(files: [pdf])

        let item = try #require(rig.composer.items().first)
        if case .preparing = item.state {} else { Issue.record("The chip shows progress") }
        #expect(!canSendWithoutText(rig.composer), "Send is disabled")
        #expect(shown(rig.composer).blockedHint == "Waiting for lease.pdf", "Its VoiceOver hint says what it waits for")
        rig.preparer.release()
        #expect(await settled(rig.composer))
        #expect(rig.composer.drafts.allSatisfy { $0.attachment != nil })
        #expect(canSendWithoutText(rig.composer), "Send is enabled once the PDF is ready")
    }

    @Test(.spec("chat-attachments/damaged-file"))
    func damagedFile() async throws {
        let rig = try await rig(preparer: FakePreparer(.fails))
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        let pdf = try file("broken.pdf", in: rig.directory.appending(path: "in"))

        rig.composer.add(files: [pdf])

        #expect(await settled(rig.composer))
        #expect(rig.composer.items().first?.state == .failed, "The chip says it couldn't be read")
        #expect(!canSendWithoutText(rig.composer), "It can't be sent…")
        #expect(shown(rig.composer).blockedHint == "Remove broken.pdf to send")
        rig.composer.remove(try #require(rig.composer.drafts.first?.id))
        #expect(shown(rig.composer).blockedHint == nil, "…until it is removed")
    }

    @Test(.spec("chat-attachments/document-with-no-text"))
    func documentWithNoText() async throws {
        let rig = try await rig()
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        let blank = try file("blank.pdf", in: rig.directory.appending(path: "in"))
        // The fake preparer finds text. Mark this one empty through a preparer that reports none.
        let composer = ComposerAttachmentsModel(
            conversationID: rig.conversationID, store: FileAttachmentStore(directory: rig.directory),
            preparer: EmptyDocumentPreparer(), picker: rig.picker)

        composer.add(files: [blank])

        #expect(await settled(composer))
        #expect(composer.items().first?.state == .noText, "The chip says no text was found")
        #expect(composer.takeForSending().count == 1, "It can still be sent")
    }

    @Test(.spec("chat-attachments/unsent-draft-attachments-are-discarded"))
    func unsentDraftIsDiscarded() async throws {
        let rig = try await rig()
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        rig.composer.add(imageData: Data([1]), from: .library)
        #expect(await settled(rig.composer))
        let saved = try #require(rig.composer.drafts.first?.attachment)
        let url = FileAttachmentStore(directory: rig.directory).fileURL(for: saved)
        #expect(FileManager.default.fileExists(atPath: url.path))

        rig.composer.discardAll()

        #expect(rig.composer.drafts.isEmpty)
        #expect(await eventually { !FileManager.default.fileExists(atPath: url.path) })
    }

    @Test(.spec("chat-attachments/camera-access-is-denied"))
    func cameraAccessIsDenied() async throws {
        let rig = try await rig(camera: FakePermissions(statuses: [.camera: .denied]))
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        var opened = 0
        rig.composer.openSettings = { opened += 1 }

        #expect(await rig.composer.mayOpenCamera() == false, "The camera doesn't open")

        #expect(rig.composer.notice?.message == "Camera access is off for IBuddy.")
        #expect(rig.composer.notice?.actionTitle == "Open Settings")
        rig.composer.performNoticeAction()
        #expect(opened == 1)
        #expect(rig.composer.drafts.isEmpty, "Nothing is attached")
    }
}

// MARK: Loading

extension ComposerAttachmentsModelTests {
    @Test(.spec("chat-attachments/a-photo-shows-while-it-loads"))
    func aPhotoShowsWhileItLoads() async throws {
        let rig = try await rig()
        defer { try? FileManager.default.removeItem(at: rig.directory) }
        let (gate, open) = AsyncStream<Void>.makeStream()
        let loads = Mutex(0)
        let slow: ComposerAttachmentsModel.PhotoLoader = {
            loads.withLock { $0 += 1 }
            for await _ in gate { break }
            try Task.checkCancellation()
            return AttachmentImages.png
        }

        rig.composer.add(photos: [slow, slow])

        #expect(rig.composer.drafts.map(\.name) == ["Photo 1", "Photo 2"], "Each shows at once")
        #expect(rig.composer.items().allSatisfy { if case .preparing = $0.state { true } else { false } })
        #expect(!canSendWithoutText(rig.composer), "Send waits for them")
        #expect(await eventually { loads.withLock { $0 } == 2 })

        rig.composer.remove(try #require(rig.composer.drafts.first?.id))
        open.yield()
        open.yield()
        open.finish()

        #expect(await settled(rig.composer))
        #expect(rig.composer.drafts.map(\.name) == ["Photo 2"], "The removed one is gone")
        #expect(rig.composer.drafts.first?.attachment != nil && canSendWithoutText(rig.composer))
        let kept = try FileManager.default.subpathsOfDirectory(atPath: rig.directory.path)
            .filter { !$0.hasSuffix(rig.conversationID.uuidString) }
        #expect(kept.count == 1, "Only the photo that loaded was saved: \(kept)")
    }
}
