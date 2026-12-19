internal import CoreGraphics
public import Foundation
public import IBuddyCore
public import IBuddyDesignSystem
public import IBuddyServices
public import Observation
internal import SwiftUI

/// Loads what a sent message's attachments look like: a thumbnail for an image, and whether the stored copy is
/// still there.
///
/// Thumbnails are decoded at display size from the stored file and kept, never decoded from the full image on
/// each draw.
@Observable @MainActor
public final class SentAttachmentLoader {
    private let store: (any AttachmentStore)?
    private var thumbnails: [UUID: CGImage] = [:]
    private var missing: Set<UUID> = []
    private var loaded: Set<UUID> = []

    /// Creates a loader over the attachment store.
    public init(store: (any AttachmentStore)?) {
        self.store = store
    }

    /// Reads whatever the loader doesn't know yet about `attachments`.
    public func load(_ attachments: [InputAttachment]) async {
        guard let store else { return }
        for attachment in attachments where !loaded.contains(attachment.id) {
            loaded.insert(attachment.id)
            let exists = await store.exists(attachment)
            let image = exists ? await store.thumbnail(for: attachment, maxPixelSize: 256) : nil
            let result = (exists: exists, image: image)
            if !result.exists { missing.insert(attachment.id) }
            if let image = result.image { thumbnails[attachment.id] = image }
        }
    }

    /// The items a sent message's strip draws.
    public func items(for attachments: [InputAttachment]) -> [AttachmentItem] {
        attachments.map { attachment in
            AttachmentItem(
                id: attachment.id, name: attachment.filename, kind: attachment.kind == .image ? .image : .document,
                typeLabel: attachment.kind == .document ? Self.label(of: attachment) : nil,
                sizeText: ByteCountFormatStyle(style: .file).format(Int64(attachment.byteCount)),
                thumbnail: thumbnails[attachment.id].map { Image(decorative: $0, scale: 1) },
                state: missing.contains(attachment.id)
                    ? .missing : (attachment.extraction?.isEmpty == true ? .noText : .ready))
        }
    }

    /// Where the stored copy is, to preview it, or `nil` when it is gone.
    public func url(for id: UUID, in attachments: [InputAttachment]) -> URL? {
        guard !missing.contains(id), let attachment = attachments.first(where: { $0.id == id }) else { return nil }
        return store?.fileURL(for: attachment)
    }

    private static func label(of attachment: InputAttachment) -> String? {
        let ext = URL(fileURLWithPath: attachment.storagePath).pathExtension
        return ext.isEmpty ? nil : ext.uppercased()
    }
}
