internal import CoreGraphics
public import Foundation
public import IBuddyAgent
public import IBuddyCore
public import IBuddyDesignSystem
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
    private let picker: ModelPickerModel
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var photoNumber = 1

    /// The attachments, in the order they were added.
    public private(set) var drafts: [Draft] = []
    /// A notice about something that just happened: a limit, an unsupported file, camera access.
    public private(set) var eventNotice: ComposerNoticeContent?
    private var dismissedStateKey: String?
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
    public init(
        conversationID: UUID, store: any AttachmentStore, preparer: any AttachmentPreparing, picker: ModelPickerModel
    ) {
        self.conversationID = conversationID
        self.store = store
        self.preparer = preparer
        self.picker = picker
    }

    // MARK: Adding

    /// How many more attachments a message can take.
    public var remaining: Int { max(0, AttachmentLimits.maxPerMessage - drafts.count) }

    /// Adds a photo from the library, the camera, or the clipboard.
    public func add(imageData: Data, from source: Source) {
        let name: String
        switch source {
        case .library:
            name = String(format: String(localized: "attachment.name.photo", bundle: .module), photoNumber)
            photoNumber += 1
        case .camera: name = String(localized: "attachment.name.camera", bundle: .module)
        case .pasted: name = String(localized: "attachment.name.pasted", bundle: .module)
        case .file(let fileName, _): name = fileName
        }
        var type = UTType.jpeg
        if case .file(_, let fileType) = source { type = fileType }
        enqueue(data: imageData, name: name, type: type)
    }

    /// Adds files from Files or a drop.
    ///
    /// A file that can't be attached says why in a notice, and the others are still added.
    public func add(files urls: [URL]) {
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard drafts.count < AttachmentLimits.maxPerMessage else {
                event(.limit)
                continue
            }
            let type =
                (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
                ?? UTType(filenameExtension: url.pathExtension)
            guard let type, AttachmentLimits.kind(of: type) != nil else {
                event(.unsupported)
                continue
            }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size <= AttachmentLimits.maxBytes else {
                event(.tooLarge)
                continue
            }
            guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
                event(.unreadable)
                continue
            }
            enqueue(data: data, name: url.lastPathComponent, type: type)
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
            onPasteImages: { [weak self] in self?.addPasted($0) }, onDropFiles: { [weak self] in self?.add(files: $0) })
    }

    /// Reports that the camera can't be used because access is off.
    public func cameraAccessIsOff() { event(.cameraOff) }

    private func enqueue(data: Data, name: String, type: UTType) {
        guard drafts.count < AttachmentLimits.maxPerMessage else { return event(.limit) }
        guard data.count <= AttachmentLimits.maxBytes else { return event(.tooLarge) }
        guard let kind = AttachmentLimits.kind(of: type) else { return event(.unsupported) }
        eventNotice = nil
        let id = UUID()
        drafts.append(
            Draft(
                id: id, name: name, kind: kind, byteCount: data.count, typeLabel: Self.label(for: type),
                thumbnail: nil, state: .preparing(progress: nil)))
        updatePicker()
        let (store, preparer, conversationID) = (store, preparer, conversationID)
        tasks[id] = Task { [weak self] in
            do {
                let prepared = try await preparer.prepare(data, filename: name, type: type) { [weak self] fraction in
                    Task { @MainActor in self?.setProgress(fraction, of: id) }
                }
                try Task.checkCancellation()
                let thumbnail = kind == .image ? Self.thumbnail(from: prepared.data) : nil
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

// MARK: What the routing says

extension ComposerAttachmentsModel {

    /// What sending the draft would do.
    public var preview: RoutingPreview? {
        picker.snapshot?.preview(imageCount: imageCount)
    }

    /// What the composer says about the images, from the routing preview, or `nil`.
    private var stateNotice: (content: ComposerNoticeContent, proposal: ModelChoice?)? {
        guard imageCount > 0, let preview, let snapshot = picker.snapshot else { return nil }
        let name = picker.title
        switch preview {
        case .serves: return nil
        case .moves(let provider):
            let target = snapshot.settingsModels[provider.id]?.displayName ?? provider.displayName
            return (
                ComposerNoticeContent(
                    message: String(format: String(localized: "notice.moves", bundle: .module), target),
                    symbol: "arrow.triangle.swap",
                    priority: .state, id: "state.moves"), nil
            )
        case .stops(let reason, let offer):
            let target = offer.map { switchChoice(for: $0) }
            let actionTitle = target.map {
                String(format: String(localized: "notice.switch", bundle: .module), $0.displayName ?? name)
            }
            switch reason {
            case .cannotReadImages:
                return (
                    ComposerNoticeContent(
                        message: String(format: String(localized: "notice.cannotSee", bundle: .module), name),
                        symbol: "photo", actionTitle: actionTitle, priority: .state, id: "state.cannotSee"), target
                )
            case .noModelCanReadImages:
                return (
                    ComposerNoticeContent(
                        message: String(localized: "notice.noModelCanSee", bundle: .module), symbol: "photo",
                        priority: .state, id: "state.noModel"), nil
                )
            case .tooManyImages(let limit):
                let excess = imageCount - limit
                let message: String
                if limit == 0 {
                    message = String(format: String(localized: "notice.noRoom", bundle: .module), name)
                } else if let target {
                    message = String(
                        format: String(localized: "notice.tooMany.switch", bundle: .module), name, Self.images(limit),
                        excess, target.displayName ?? name)
                } else {
                    message = String(
                        format: String(localized: "notice.tooMany", bundle: .module), name, Self.images(limit), excess)
                }
                return (
                    ComposerNoticeContent(
                        message: message, symbol: "photo", actionTitle: actionTitle, priority: .state,
                        id: "state.tooMany"), target
                )
            default: return nil
            }
        }
    }

    /// The model a notice's switch action moves the conversation to.
    private func switchChoice(for offer: ProviderOffer) -> ModelChoice {
        if offer.id == .chatGPT, let choice = picker.chatGPTChoice() { return choice }
        if offer.isOnDevice {
            return ModelChoice(
                providerID: offer.id.rawValue, displayName: String(localized: "model.title.onDevice", bundle: .module))
        }
        return ModelChoice(providerID: offer.id.rawValue, displayName: offer.displayName)
    }

    /// A key that changes when the draft's images or the conversation's model do, so a dismissed notice comes back.
    private var draftKey: String { "\(imageCount)|\(picker.current.providerID)|\(picker.current.modelID ?? "")" }

    /// The notice to show: an event first, else a state notice the user hasn't dismissed.
    public var notice: ComposerNoticeContent? {
        if let eventNotice { return eventNotice }
        guard let state = stateNotice, dismissedStateKey != "\(state.content.id)|\(draftKey)" else { return nil }
        return state.content
    }

    /// Why Send is disabled, from the routing: no model can take the draft's images.
    public var sendBlockedHint: String? {
        guard imageCount > 0, case .stops(let reason, let offer)? = preview, offer == nil else { return nil }
        switch reason {
        case .cannotReadImages, .noModelCanReadImages:
            return String(localized: "send.hint.removeImages", bundle: .module)
        case .tooManyImages(let limit):
            let excess = max(imageCount - limit, 1)
            return String(localized: "send.hint.removeCount \(excess)", bundle: .module)
        default: return nil
        }
    }

    /// What Send's hint says while it is enabled: that sending will stop.
    public var sendHint: String? {
        guard imageCount > 0, case .stops(let reason, let offer)? = preview, offer != nil else { return nil }
        let name = picker.title
        switch reason {
        case .cannotReadImages: return String(format: String(localized: "send.hint.cannotSee", bundle: .module), name)
        case .tooManyImages: return String(format: String(localized: "send.hint.tooMany", bundle: .module), name)
        default: return nil
        }
    }

    // MARK: Notices

    /// Dismisses the notice.
    ///
    /// A state notice stays away until the images or the model change.
    public func dismissNotice() {
        if eventNotice != nil {
            eventNotice = nil
        } else if let state = stateNotice {
            dismissedStateKey = "\(state.content.id)|\(draftKey)"
        }
    }

    /// The notice's action: open Settings, or switch the conversation's model.
    public func performNoticeAction() {
        if eventNotice?.id == "event.cameraOff" {
            openSettings()
            return
        }
        guard let choice = stateNotice?.proposal else { return }
        proposeSwitch(to: choice)
    }

    /// Switches the conversation to `choice`, after the user confirms when it moves an on-device conversation to
    /// OpenAI.
    public func proposeSwitch(to choice: ModelChoice) {
        let proposal = SwitchProposal(choice: choice, needsConfirmation: picker.movesToCloud(choice))
        if proposal.needsConfirmation {
            pendingSwitch = proposal
        } else {
            Task { await picker.select(choice) }
        }
    }

    /// The user confirmed the pending switch.
    public func confirmSwitch() {
        guard let proposal = pendingSwitch else { return }
        pendingSwitch = nil
        Task { await picker.select(proposal.choice) }
    }

    // MARK: Event notices

    private enum Event { case limit, unsupported, tooLarge, unreadable, cameraOff }

    private func event(_ event: Event) {
        let key: String
        var action: String?
        var symbol = "exclamationmark.circle"
        switch event {
        case .limit: key = "notice.limit"
        case .unsupported: key = "notice.unsupported"
        case .tooLarge: key = "notice.tooLarge"
        case .unreadable: key = "notice.unreadable"
        case .cameraOff:
            key = "notice.cameraOff"
            action = String(localized: "action.openSettings", bundle: .module)
            symbol = "camera"
        }
        eventNotice = ComposerNoticeContent(
            message: String(localized: String.LocalizationValue(key), bundle: .module), symbol: symbol,
            actionTitle: action, priority: .event, id: "event.\(event)")
    }
}
