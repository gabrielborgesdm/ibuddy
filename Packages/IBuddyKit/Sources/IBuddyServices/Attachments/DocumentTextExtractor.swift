public import Foundation
public import IBuddyCore
public import UniformTypeIdentifiers

/// The text read from a document, and what reading it found.
public struct ExtractedDocument: Sendable, Hashable {
    /// The text, with page, sheet or slide markers where the format has them.
    public let text: String
    /// What reading found.
    public let summary: ExtractionSummary

    /// Creates an extracted document.
    public init(text: String, summary: ExtractionSummary) {
        self.text = text
        self.summary = summary
    }
}

/// Why a document couldn't be read.
public enum DocumentExtractionError: Error, Sendable, Hashable {
    /// The format isn't one IBuddy reads.
    case unsupported
    /// The file is damaged or isn't what its type says.
    case unreadable
    /// The file is binary, not text.
    case binary
    /// The file is encrypted or password protected.
    case encrypted
    /// The file would expand to more than IBuddy reads (a zip bomb, or a huge sheet).
    case tooLarge
}

/// Reads the text of a document on the device, with no network request.
public protocol DocumentExtracting: Sendable {
    /// Extracts the text of `data`, a file of type `type`.
    ///
    /// - Parameters:
    ///   - data: The file's bytes.
    ///   - type: The file's type.
    ///   - progress: Called with a fraction from 0 to 1 as pages, sheets or slides are read.
    /// - Returns: The text, and what reading it found.
    /// - Throws: ``DocumentExtractionError``, or `CancellationError` when the task is cancelled.
    func extract(
        _ data: Data, type: UTType, progress: (@Sendable (Double) -> Void)?
    ) async throws -> ExtractedDocument
}

/// Reads text formats, RTF, PDF and Office documents.
public struct DocumentTextExtractor: DocumentExtracting {
    /// Creates an extractor.
    public init() {}

    @concurrent
    public func extract(
        _ data: Data, type: UTType, progress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> ExtractedDocument {
        try Task.checkCancellation()
        if type.conforms(to: .pdf) { return try await PDFTextReader().read(data, progress: progress) }
        if let office = OOXMLFormat(type) { return try OOXMLReader().read(data, as: office, progress: progress) }
        if type.conforms(to: .rtf) { return try RTFTextReader.read(data) }
        if type.conforms(to: .text) || type.conforms(to: .json) || type.conforms(to: .sourceCode) {
            return try PlainTextReader.read(data)
        }
        throw DocumentExtractionError.unsupported
    }
}
