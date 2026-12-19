public import CoreGraphics
public import Foundation
internal import IBuddyAgent
public import IBuddyCore
public import IBuddyDesignSystem
public import IBuddyServices
internal import ImageIO
internal import SwiftUI
public import UniformTypeIdentifiers

extension ComposerAttachmentsModel {
    /// One attachment in the draft.
    public struct Draft: Identifiable {
        /// How the attachment is doing.
        public enum State {
            /// Being read or downscaled, with a fraction from 0 to 1 when it's known.
            case preparing(progress: Double?)
            /// Saved and ready to send.
            case ready(InputAttachment)
            /// It couldn't be read.
            case failed
        }

        /// Identifies the attachment in the draft.
        public let id: UUID
        /// The name shown.
        public var name: String
        /// Image or document.
        public var kind: AttachmentKind
        /// The size of the original, in bytes.
        public var byteCount: Int
        /// The type's short name, such as "PDF".
        public var typeLabel: String?
        /// A small picture, for an image.
        public var thumbnail: CGImage?
        /// Where it stands.
        public var state: State

        /// The attachment, once it is ready.
        public var attachment: InputAttachment? {
            if case .ready(let attachment) = state { attachment } else { nil }
        }
    }

    /// Where an attachment came from, which decides its name.
    public enum Source: Sendable {
        case library, camera, pasted
        /// A file with its own name, from Files or a drop.
        case file(name: String, type: UTType)
    }

    /// A model the notice offers, waiting for the user to confirm.
    public struct SwitchProposal: Equatable {
        /// The model to switch to.
        public let choice: ModelChoice
        /// Whether it moves an on-device conversation to OpenAI, so the user confirms first.
        public let needsConfirmation: Bool
    }

    // MARK: State of the draft

    /// How many images the draft holds.
    public var imageCount: Int { drafts.filter { $0.kind == .image }.count }

    /// The items the tray draws.
    public func items() -> [AttachmentItem] {
        drafts.map { draft in
            let state: AttachmentItem.State
            switch draft.state {
            case .preparing(let progress): state = .preparing(progress: progress)
            case .failed: state = .failed
            case .ready(let attachment): state = attachment.extraction?.isEmpty == true ? .noText : .ready
            }
            return AttachmentItem(
                id: draft.id, name: draft.name, kind: draft.kind == .image ? .image : .document,
                typeLabel: draft.typeLabel, sizeText: Self.sizeText(draft.byteCount),
                thumbnail: draft.thumbnail.map { Image(decorative: $0, scale: 1) }, state: state)
        }
    }

    /// "Sent to ChatGPT (OpenAI)", while the draft has attachments and a cloud model will answer.
    public var destinationNote: String? {
        guard !drafts.isEmpty else { return nil }
        switch preview {
        case .serves(let provider) where !provider.isOnDevice, .moves(to: let provider) where !provider.isOnDevice:
            return String(localized: "attachment.destination.chatGPT", bundle: .module)
        default: return nil
        }
    }

    // MARK: Helpers

    static func label(for type: UTType) -> String? {
        if type.conforms(to: .image) { return nil }
        if type.conforms(to: .pdf) { return "PDF" }
        return type.preferredFilenameExtension?.uppercased()
    }

    /// "1 image", "3 images".
    static func images(_ count: Int) -> String {
        String(localized: "attachment.images \(count)", bundle: .module)
    }

    static func sizeText(_ bytes: Int) -> String {
        ByteCountFormatStyle(style: .file).format(Int64(bytes))
    }

    /// A picture at most 256 px on its longest side, for the tray.
    nonisolated static func thumbnail(from data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 256,
            ] as CFDictionary)
    }
}
