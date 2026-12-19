public import CoreGraphics
public import Foundation
public import IBuddyCore
internal import ImageIO

/// An attachment that has been prepared on the device and is ready to be kept.
public struct PreparedAttachment: Sendable, Hashable {
    /// The id the stored attachment will have.
    public let id: UUID
    /// The name to show, and the source named in the untrusted wrapper.
    public let filename: String
    /// The uniform type identifier of the original file.
    public let typeIdentifier: String
    /// Whether it is an image or a document.
    public let kind: AttachmentKind
    /// The bytes to keep: the downscaled image, or the original document.
    public let data: Data
    /// The extension of the kept copy, without a dot.
    public let fileExtension: String
    /// The text read from a document.
    public let extractedText: String?
    /// What reading the document found.
    public let extraction: ExtractionSummary?

    /// Creates a prepared attachment.
    public init(
        id: UUID = UUID(), filename: String, typeIdentifier: String, kind: AttachmentKind, data: Data,
        fileExtension: String, extractedText: String? = nil, extraction: ExtractionSummary? = nil
    ) {
        self.id = id
        self.filename = filename
        self.typeIdentifier = typeIdentifier
        self.kind = kind
        self.data = data
        self.fileExtension = fileExtension
        self.extractedText = extractedText
        self.extraction = extraction
    }
}

/// Why an attachment couldn't be read back.
public enum AttachmentStoreError: Error, Sendable, Hashable {
    /// The stored copy doesn't exist anymore.
    case missing
}

/// Keeps the copies of files the user attached, one folder per conversation.
///
/// Copies are protected at rest. A conversation's folder is the unit of deletion.
public protocol AttachmentStore: Sendable {
    /// Keeps `prepared` with the conversation `conversationID` and describes it.
    func save(_ prepared: PreparedAttachment, in conversationID: UUID) async throws -> InputAttachment
    /// The bytes of the kept copy.
    ///
    /// - Throws: ``AttachmentStoreError/missing`` when the copy is gone.
    func data(for attachment: InputAttachment) async throws -> Data
    /// The text extracted from a document.
    ///
    /// - Throws: ``AttachmentStoreError/missing`` when it is gone.
    func extractedText(for attachment: InputAttachment) async throws -> String
    /// Where the kept copy lives, for a preview. It may not exist.
    func fileURL(for attachment: InputAttachment) -> URL
    /// Whether the kept copy is still there.
    func exists(_ attachment: InputAttachment) async -> Bool
    /// A small picture of a kept image, decoded off the main thread.
    ///
    /// - Parameters:
    ///   - attachment: The image.
    ///   - maxPixelSize: The longest side, in pixels.
    /// - Returns: The picture, or `nil` when there is none.
    func thumbnail(for attachment: InputAttachment, maxPixelSize: Int) async -> CGImage?
    /// Deletes one attachment's files.
    func remove(_ attachment: InputAttachment) async throws
    /// Deletes every file of a conversation.
    func removeAll(conversationID: UUID) async throws
    /// Deletes what no saved message references.
    ///
    /// - Parameter referenced: For each conversation that exists, the ids of the attachments its messages use.
    ///   A folder for any other conversation is deleted, and so is a file in a kept folder whose attachment isn't
    ///   listed.
    /// - Throws: The file system's error when something can't be deleted.
    func sweep(keeping referenced: [UUID: Set<UUID>]) async throws
}

extension AttachmentStore {
    /// Looks for the file at ``fileURL(for:)``, off the main thread.
    @concurrent
    public func exists(_ attachment: InputAttachment) async -> Bool {
        FileManager.default.fileExists(atPath: fileURL(for: attachment).path)
    }

    /// Decodes the file at ``fileURL(for:)`` at the size asked for, off the main thread.
    @concurrent
    public func thumbnail(for attachment: InputAttachment, maxPixelSize: Int) async -> CGImage? {
        guard attachment.kind == .image,
            let source = CGImageSourceCreateWithURL(fileURL(for: attachment) as CFURL, nil)
        else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ] as CFDictionary)
    }
}
