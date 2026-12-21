public import Foundation
internal import IBuddyCore
public import UniformTypeIdentifiers

/// Why a file couldn't be attached.
public enum AttachmentPreparationError: Error, Sendable, Hashable {
    /// The format isn't one IBuddy reads.
    case unsupportedType
    /// The file is larger than the limit.
    case tooLarge
    /// The file couldn't be read.
    case unreadable
}

/// Prepares a file for sending: an image is downscaled and stripped, a document's text is extracted.
public protocol AttachmentPreparing: Sendable {
    /// Prepares the file in `data`.
    ///
    /// - Parameters:
    ///   - data: The file's bytes.
    ///   - filename: The name to show.
    ///   - type: The file's type.
    ///   - progress: Called with a fraction from 0 to 1 as pages, sheets or slides are read.
    /// - Returns: The file ready to save and send.
    /// - Throws: ``AttachmentPreparationError``, or `CancellationError` when the task is cancelled.
    func prepare(
        _ data: Data, filename: String, type: UTType, progress: (@Sendable (Double) -> Void)?
    ) async throws -> PreparedAttachment
}

/// Prepares attachments with ``ImagePreparer`` and a ``DocumentExtracting``, all on the device.
public struct AttachmentPreparer: AttachmentPreparing {
    private let images: ImagePreparer
    private let documents: any DocumentExtracting

    /// Creates a preparer.
    public init(images: ImagePreparer = ImagePreparer(), documents: any DocumentExtracting = DocumentTextExtractor()) {
        self.images = images
        self.documents = documents
    }

    public func prepare(
        _ data: Data, filename: String, type: UTType, progress: (@Sendable (Double) -> Void)?
    ) async throws -> PreparedAttachment {
        guard let kind = AttachmentLimits.kind(of: type) else { throw AttachmentPreparationError.unsupportedType }
        guard data.count <= AttachmentLimits.maxBytes else { throw AttachmentPreparationError.tooLarge }
        do {
            switch kind {
            case .image:
                let image = try images.prepare(data)
                return PreparedAttachment(
                    filename: filename, typeIdentifier: type.identifier, kind: .image, data: image.data,
                    fileExtension: image.fileExtension, original: data,
                    originalHasLocation: ImagePreparer.hasLocation(in: data))
            case .document:
                let extracted = try await documents.extract(data, type: type, progress: progress)
                return PreparedAttachment(
                    filename: filename, typeIdentifier: type.identifier, kind: .document, data: data,
                    fileExtension: type.preferredFilenameExtension ?? URL(fileURLWithPath: filename).pathExtension,
                    extractedText: extracted.text, extraction: extracted.summary)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AttachmentPreparationError.unreadable
        }
    }
}
