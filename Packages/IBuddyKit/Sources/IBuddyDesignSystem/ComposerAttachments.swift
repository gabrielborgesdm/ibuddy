public import SwiftUI
internal import UniformTypeIdentifiers

/// What the composer shows and does for attachments: the draft's items, a notice, and how to add more.
///
/// It holds plain values and closures, so the design system imports no photo, camera or file framework. Pass
/// `nil` to ``Composer`` to get the composer without a **+** button.
public struct ComposerAttachments {
    /// The attachments in the draft, in the order they were added.
    public var items: [AttachmentItem]
    /// Where the attachments will be sent, such as "Sent to ChatGPT (OpenAI)", or `nil` when nowhere.
    public var destinationNote: String?
    /// A notice about the draft, or `nil`.
    ///
    /// The caller has already picked which one to show among its own.
    public var notice: ComposerNoticeContent?
    /// Why Send is disabled, or `nil`.
    ///
    /// It becomes Send's VoiceOver hint.
    public var sendBlockedHint: String?
    /// What Send's VoiceOver hint says while it is enabled, for example that sending will stop.
    public var sendHint: String?
    /// The rows of the **+** menu.
    public var addMenu: AnyView
    /// Removes an attachment.
    public var onRemove: (UUID) -> Void
    /// The notice's action was tapped.
    public var onNoticeAction: () -> Void
    /// The notice was dismissed.
    public var onNoticeDismiss: () -> Void
    /// Images were pasted into the field.
    public var onPasteImages: (([Data]) -> Void)?
    /// Files were dropped on the composer.
    public var onDropFiles: (([URL]) -> Void)?

    /// Creates the attachments' content.
    public init(
        items: [AttachmentItem] = [], destinationNote: String? = nil, notice: ComposerNoticeContent? = nil,
        sendBlockedHint: String? = nil, sendHint: String? = nil, addMenu: AnyView = AnyView(EmptyView()),
        onRemove: @escaping (UUID) -> Void = { _ in }, onNoticeAction: @escaping () -> Void = {},
        onNoticeDismiss: @escaping () -> Void = {}, onPasteImages: (([Data]) -> Void)? = nil,
        onDropFiles: (([URL]) -> Void)? = nil
    ) {
        self.items = items
        self.destinationNote = destinationNote
        self.notice = notice
        self.sendBlockedHint = sendBlockedHint
        self.sendHint = sendHint
        self.addMenu = addMenu
        self.onRemove = onRemove
        self.onNoticeAction = onNoticeAction
        self.onNoticeDismiss = onNoticeDismiss
        self.onPasteImages = onPasteImages
        self.onDropFiles = onDropFiles
    }

    /// Whether any attachment is still being prepared or couldn't be read.
    var hasUnfinishedItem: Bool {
        items.contains {
            switch $0.state {
            case .preparing, .failed: true
            case .ready, .noText, .missing: false
            }
        }
    }

    /// Why Send is disabled: the caller's reason, or the attachment it waits for or must lose.
    var blockedHint: String? {
        if let sendBlockedHint { return sendBlockedHint }
        if let preparing = items.first(where: { if case .preparing = $0.state { true } else { false } }) {
            return String(format: DSString.resolve("composer.send.hint.preparing"), preparing.name)
        }
        if let failed = items.first(where: { $0.state == .failed }) {
            return String(format: DSString.resolve("composer.send.hint.failed"), failed.name)
        }
        return nil
    }
}

/// An image that was pasted.
struct PastedImage: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { Self(data: $0) }
    }
}

/// A file that was dropped, copied somewhere that outlives the drop.
struct DroppedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .item) { received in
            let folder = DroppedFiles.root.appending(path: "\(DroppedFiles.prefix)\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let copy = folder.appending(path: received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return Self(url: copy)
        }
    }
}

/// The copies that dropping files on the composer makes, each in a folder of its own in the temporary folder.
///
/// A copy is deleted once it is read or turned down. Copies left by a drop that never finished, for example
/// because the app quit, are deleted at the next launch.
public enum DroppedFiles {
    static let prefix = "drops-"
    /// The temporary folder, where the drops' folders are made.
    public static var root: URL { FileManager.default.temporaryDirectory }

    /// Deletes the copy at `url` and its folder.
    ///
    /// A file that isn't a drop's copy is left alone.
    public static func discard(_ url: URL) {
        let folder = url.deletingLastPathComponent()
        guard folder.lastPathComponent.hasPrefix(prefix),
            folder.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path
        else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Deletes every copy left behind.
    ///
    /// Call it at launch, before anything can be dropped.
    ///
    /// - Parameter folder: Where the copies are: the temporary folder, unless a test gives one of its own.
    public static func sweep(in folder: URL = root) {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for folder in folders where folder.lastPathComponent.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: folder)
        }
    }
}

/// Takes pasted images into the field, where the system allows it.
struct PasteImagesModifier: ViewModifier {
    let onPaste: (([Data]) -> Void)?

    func body(content: Content) -> some View {
        if #available(iOS 27.0, macOS 13.0, *), let onPaste {
            content.pasteDestination(for: PastedImage.self) { images in onPaste(images.map(\.data)) }
        } else {
            content
        }
    }
}

/// Takes files dropped on the composer.
struct DropFilesModifier: ViewModifier {
    let onDrop: (([URL]) -> Void)?

    func body(content: Content) -> some View {
        if let onDrop {
            content.dropDestination(for: DroppedFile.self) { files, _ in
                onDrop(files.map(\.url))
                return !files.isEmpty
            }
        } else {
            content
        }
    }
}
