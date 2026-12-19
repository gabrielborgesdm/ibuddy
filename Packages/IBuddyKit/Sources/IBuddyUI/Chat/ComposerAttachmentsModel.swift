internal import CoreGraphics
public import Foundation
internal import IBuddyAgent
public import IBuddyCore
public import IBuddyDesignSystem
public import IBuddyPluginSDK
public import IBuddyServices
internal import ImageIO
public import Observation
public import SwiftUI
internal import UniformTypeIdentifiers

/// The attachments of the message being written: choosing, preparing and removing them, and what the composer
/// says about them.
///
/// Every note the composer shows about where attachments go, and whether Send works, comes from the routing
/// preview, the same decision a turn makes, so it always matches what sending does.
@Observable @MainActor
public final class ComposerAttachmentsModel {
    private let conversationID: UUID
    private let store: any AttachmentStore
    private let preparer: any AttachmentPreparing
    let picker: ModelPickerModel
    private let camera: (any PermissionsBroker)?
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var photoNumber = 1

    /// The attachments, in the order they were added.
    public private(set) var drafts: [Draft] = []
    /// A notice about something that just happened: a limit, an unsupported file, camera access.
    public internal(set) var eventNotice: ComposerNoticeContent?
    var dismissedStateKey: String?
    /// The model the user is being asked to switch to, or `nil`.
    public var pendingSwitch: SwitchProposal?
    /// Opens Settings, for a notice about camera access.
    public var openSettings: () -> Void = {}

    /// Creates the model.
    ///
    /// - Parameters:
    ///   - conversationID: The conversation the attachments belong to.
    ///   - store: Keeps the prepared files.
    ///   - preparer: Prepares them on the device.
    ///   - picker: Knows the conversation's model and routing.
    ///   - camera: Says whether the camera can be used, or `nil` to let the camera ask.
    public init(
        conversationID: UUID, store: any AttachmentStore, preparer: any AttachmentPreparing, picker: ModelPickerModel,
        camera: (any PermissionsBroker)? = nil
    ) {
        self.conversationID = conversationID
        self.store = store
        self.preparer = preparer
        self.picker = picker
        self.camera = camera
    }

    // MARK: Adding

    /// How many more attachments a message can take.
    public var remaining: Int { max(0, AttachmentLimits.maxPerMessage - drafts.count) }

    /// Whether another attachment can be added.
    ///
    /// At the limit, the **+** menu's rows are turned off.
    public var canAddMore: Bool { remaining > 0 }

    /// Adds a photo from the camera or the clipboard, or a picture that is already loaded.
    public func add(imageData: Data, from source: Source) {
        guard hasRoom() else { return }
        var type = UTType.jpeg
        if case .file(_, let fileType) = source { type = fileType }
        enqueue(name: name(for: source), type: type, byteCount: imageData.count) { imageData }
    }

    /// Loads a photo chosen in the library, or returns `nil` when it can't be loaded.
    public typealias PhotoLoader = @Sendable () async throws -> Data?

    /// Adds photos chosen in the library.
    ///
    /// Each shows as preparing at once, while it loads. Removing it, or leaving the conversation, stops the load.
    public func add(photos loaders: [PhotoLoader]) {
        for load in loaders {
            guard hasRoom() else { return }
            enqueue(name: name(for: .library), type: .jpeg, byteCount: nil, load: load)
        }
    }

    /// Adds files from Files.
    ///
    /// A file that can't be attached says why in a notice, and the others are still added. Files are read off
    /// the main thread, while their chips show them preparing.
    public func add(files urls: [URL]) { add(urls, dropped: false) }

    /// Adds files dropped on the composer, and deletes the copies the drop made once they are read.
    public func add(droppedFiles urls: [URL]) { add(urls, dropped: true) }

    private func add(_ urls: [URL], dropped: Bool) {
        for url in urls {
            guard hasRoom(), let (type, size) = check(url) else {
                if dropped { Self.discardDrop(url) }
                continue
            }
            guard AttachmentLimits.kind(of: type) != nil else {
                if dropped { Self.discardDrop(url) }
                event(.unsupported)
                continue
            }
            enqueue(name: url.lastPathComponent, type: type, byteCount: size) {
                try await Self.read(url, removingAfterRead: dropped)
            }
        }
    }

    /// Adds what Files returned.
    ///
    /// Cancelling comes back as an error: nothing is attached and nothing is said.
    public func addFromFiles(_ result: Result<[URL], any Error>) {
        guard case .success(let urls) = result else { return }
        add(files: urls)
    }

    /// Adds images pasted into the field or from the **+** menu's Paste Image row, each named "Pasted image".
    public func addPasted(_ images: [Data]) {
        for data in images { add(imageData: data, from: .pasted) }
    }

    /// What the composer shows and calls for the draft's attachments.
    ///
    /// Pasting into the field and dropping files on the composer land here, the same as the menu's rows.
    public func composerContent(addMenu: AnyView) -> ComposerAttachments {
        ComposerAttachments(
            items: items(), destinationNote: destinationNote, notice: notice, sendBlockedHint: sendBlockedHint,
            sendHint: sendHint, addMenu: addMenu, onRemove: { [weak self] in self?.remove($0) },
            onNoticeAction: { [weak self] in self?.performNoticeAction() },
            onNoticeDismiss: { [weak self] in self?.dismissNotice() },
            onPasteImages: { [weak self] in self?.addPasted($0) },
            onDropFiles: { [weak self] in self?.add(droppedFiles: $0) })
    }

    /// Whether the camera can be opened.
    ///
    /// When access is off, a notice says so, with an action that opens Settings. When it hasn't been asked for
    /// yet, the camera asks.
    public func mayOpenCamera() async -> Bool {
        guard let camera else { return true }
        switch await camera.status(of: .camera) {
        case .denied, .restricted:
            event(.cameraOff)
            return false
        case .granted, .notDetermined:
            return true
        }
    }

    /// Whether the draft has room for one more attachment.
    ///
    /// When it doesn't, a notice says so.
    private func hasRoom() -> Bool {
        guard drafts.count < AttachmentLimits.maxPerMessage else {
            event(.limit)
            return false
        }
        return true
    }

    /// The name an attachment from `source` is shown with.
    private func name(for source: Source) -> String {
        switch source {
        case .library:
            defer { photoNumber += 1 }
            return String(format: String(localized: "attachment.name.photo", bundle: .module), photoNumber)
        case .camera: return String(localized: "attachment.name.camera", bundle: .module)
        case .pasted: return String(localized: "attachment.name.pasted", bundle: .module)
        case .file(let fileName, _): return fileName
        }
    }

    /// The type and size of the file at `url`, or `nil` after a notice when it is too large.
    private func check(_ url: URL) -> (UTType, Int)? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try? url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey])
        guard let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension) else {
            event(.unsupported)
            return nil
        }
        let size = values?.fileSize ?? 0
        guard size <= AttachmentLimits.maxBytes else {
            event(.tooLarge)
            return nil
        }
        return (type, size)
    }

    private func enqueue(
        name: String, type: UTType, byteCount: Int?, load: @escaping @Sendable () async throws -> Data?
    ) {
        if let byteCount, byteCount > AttachmentLimits.maxBytes { return event(.tooLarge) }
        guard let kind = AttachmentLimits.kind(of: type) else { return event(.unsupported) }
        eventNotice = nil
        let id = UUID()
        drafts.append(
            Draft(
                id: id, name: name, kind: kind, byteCount: byteCount ?? 0, typeLabel: Self.label(for: type),
                thumbnail: nil, state: .preparing(progress: nil)))
        updatePicker()
        let (store, preparer, conversationID) = (store, preparer, conversationID)
        tasks[id] = Task { [weak self] in
            do {
                guard let data = try await Self.load(load) else {
                    self?.fail(id)
                    return
                }
                guard data.count <= AttachmentLimits.maxBytes else {
                    self?.reject(id, because: .tooLarge)
                    return
                }
                self?.setByteCount(data.count, of: id)
                let prepared = try await preparer.prepare(data, filename: name, type: type) { [weak self] fraction in
                    Task { @MainActor in self?.setProgress(fraction, of: id) }
                }
                try Task.checkCancellation()
                let thumbnail = kind == .image ? await Self.makeThumbnail(from: prepared.data) : nil
                let saved = try await store.save(prepared, in: conversationID)
                guard !Task.isCancelled else {
                    try? await store.remove(saved)
                    return
                }
                self?.finish(id, saved, thumbnail: thumbnail)
            } catch is CancellationError {
                return
            } catch {
                self?.fail(id)
            }
        }
    }

    /// Runs `load` off the main thread.
    @concurrent
    private nonisolated static func load(_ load: @Sendable () async throws -> Data?) async throws -> Data? {
        try await load()
    }

    /// Reads a file, then deletes the copy a drop made.
    @concurrent
    private nonisolated static func read(_ url: URL, removingAfterRead: Bool) async throws -> Data {
        defer { if removingAfterRead { DroppedFiles.discard(url) } }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try Data(contentsOf: url, options: removingAfterRead ? [] : .mappedIfSafe)
    }

    /// Makes a thumbnail off the main thread.
    @concurrent
    private nonisolated static func makeThumbnail(from data: Data) async -> CGImage? { thumbnail(from: data) }

    /// Deletes the copy a drop made, for a file that wasn't attached.
    private nonisolated static func discardDrop(_ url: URL) {
        Task.detached(priority: .utility) { DroppedFiles.discard(url) }
    }

    private func setByteCount(_ byteCount: Int, of id: UUID) {
        guard let index = drafts.firstIndex(where: { $0.id == id }) else { return }
        drafts[index].byteCount = byteCount
    }

    /// Takes an attachment back out of the draft, with a notice that says why.
    private func reject(_ id: UUID, because reason: Event) {
        tasks[id] = nil
        drafts.removeAll { $0.id == id }
        updatePicker()
        event(reason)
    }

    private func setProgress(_ fraction: Double, of id: UUID) {
        guard let index = drafts.firstIndex(where: { $0.id == id }), case .preparing = drafts[index].state else {
            return
        }
        drafts[index].state = .preparing(progress: fraction)
    }

    private func finish(_ id: UUID, _ attachment: InputAttachment, thumbnail: CGImage?) {
        guard let index = drafts.firstIndex(where: { $0.id == id }) else { return }
        drafts[index].state = .ready(attachment)
        drafts[index].thumbnail = thumbnail
        tasks[id] = nil
    }

    private func fail(_ id: UUID) {
        guard let index = drafts.firstIndex(where: { $0.id == id }) else { return }
        drafts[index].state = .failed
        tasks[id] = nil
    }

    // MARK: Removing

    /// Removes an attachment from the draft and deletes its copy.
    public func remove(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
        guard let index = drafts.firstIndex(where: { $0.id == id }) else { return }
        let removed = drafts.remove(at: index)
        eventNotice = nil
        if let attachment = removed.attachment {
            let store = store
            Task { try? await store.remove(attachment) }
        }
        updatePicker()
        if drafts.isEmpty { photoNumber = 1 }
    }

    /// Deletes every attachment of the draft, for when the conversation is left without sending it.
    public func discardAll() {
        for draft in drafts { remove(draft.id) }
    }

    /// The ready attachments, handed over for sending.
    ///
    /// The draft is empty afterwards and its files are kept.
    public func takeForSending() -> [InputAttachment] {
        let ready = drafts.compactMap(\.attachment)
        drafts = []
        eventNotice = nil
        dismissedStateKey = nil
        photoNumber = 1
        updatePicker()
        return ready
    }

    private func updatePicker() { picker.draftImageCount = imageCount }
}
