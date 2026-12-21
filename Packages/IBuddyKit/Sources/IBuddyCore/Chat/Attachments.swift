public import Foundation
public import UniformTypeIdentifiers

/// What an attachment is, which decides how it is prepared and sent.
public enum AttachmentKind: String, Sendable, Hashable, Codable {
    /// A picture. It goes to a model that can read images.
    case image
    /// A file with text in it. Its text is extracted on the device and goes to every model.
    case document
}

/// What reading a document on the device found.
public struct ExtractionSummary: Sendable, Hashable, Codable {
    /// What ``unitCount`` counts.
    public enum Unit: String, Sendable, Hashable, Codable {
        case pages, sheets, slides
    }

    /// The pages, sheets or slides read, when the format has them.
    public var unitCount: Int?
    /// What ``unitCount`` counts.
    public var unit: Unit?
    /// How many characters of text were found.
    public var characters: Int
    /// Whether text recognition read at least one page.
    public var usedOCR: Bool
    /// Whether reading stopped at a limit (pages or characters) before the end of the file.
    public var stoppedAtLimit: Bool

    /// Whether the file had no readable text.
    public var isEmpty: Bool { characters == 0 }

    /// Creates a summary.
    public init(
        unitCount: Int? = nil, unit: Unit? = nil, characters: Int, usedOCR: Bool = false, stoppedAtLimit: Bool = false
    ) {
        self.unitCount = unitCount
        self.unit = unit
        self.characters = characters
        self.usedOCR = usedOCR
        self.stoppedAtLimit = stoppedAtLimit
    }
}

/// The original of a sent photo, kept next to the copy prepared for the model.
public struct AttachmentOriginal: Sendable, Hashable, Codable {
    /// Where the original lives, relative to the attachments directory.
    public let path: String
    /// Its size, in bytes.
    public let byteCount: Int
    /// Whether it carries the place it was taken.
    ///
    /// The prepared copy never does.
    public let hasLocation: Bool

    /// Creates the description.
    public init(path: String, byteCount: Int, hasLocation: Bool) {
        self.path = path
        self.byteCount = byteCount
        self.hasLocation = hasLocation
    }
}

/// A file or image the user attached to a message.
///
/// The copy IBuddy keeps lives in the attachments directory of the app group. Paths are relative to it, so a
/// restored or reinstalled app still finds them.
public struct InputAttachment: Sendable, Hashable, Codable, Identifiable {
    /// A unique id for the attachment.
    public let id: UUID
    /// The file name to show to the user.
    ///
    /// It is also the source named in the untrusted wrapper.
    public let filename: String
    /// The uniform type identifier, for example `public.jpeg`.
    public let typeIdentifier: String
    /// Whether this is an image or a document.
    public let kind: AttachmentKind
    /// Where the prepared copy lives, relative to the attachments directory.
    public let storagePath: String
    /// The size of the prepared copy, in bytes.
    public let byteCount: Int
    /// Where the extracted text lives, relative to the attachments directory.
    ///
    /// Documents only.
    public let extractedTextPath: String?
    /// What reading the document found.
    ///
    /// Documents only.
    public let extraction: ExtractionSummary?
    /// The original of an image, as it was sent. `nil` for a document, whose kept copy is the original, and for a
    /// message sent before originals were kept.
    ///
    /// Models never receive it.
    public let original: AttachmentOriginal?

    /// Creates an attachment description.
    public init(
        id: UUID = UUID(), filename: String, typeIdentifier: String, kind: AttachmentKind, storagePath: String,
        byteCount: Int, extractedTextPath: String? = nil, extraction: ExtractionSummary? = nil,
        original: AttachmentOriginal? = nil
    ) {
        self.original = original
        self.id = id
        self.filename = filename
        self.typeIdentifier = typeIdentifier
        self.kind = kind
        self.storagePath = storagePath
        self.byteCount = byteCount
        self.extractedTextPath = extractedTextPath
        self.extraction = extraction
    }
}

/// An image as a request carries it: the prepared bytes, never a path.
public struct ImageInput: Sendable, Hashable {
    /// The file name, for the model's notes about the image.
    public let filename: String
    /// `image/jpeg` or `image/png`, as the image was prepared.
    public let mediaType: String
    /// The encoded image.
    public let data: Data

    /// Creates an image input.
    public init(filename: String, mediaType: String, data: Data) {
        self.filename = filename
        self.mediaType = mediaType
        self.data = data
    }
}

/// One piece of a user message as a provider receives it.
public enum MessagePart: Sendable, Hashable {
    /// Text: the user's own, or a document's extracted text, already wrapped as untrusted.
    case text(String)
    /// An image.
    case image(ImageInput)
}

/// The limits on what a message can carry.
public enum AttachmentLimits {
    /// The most attachments in one message.
    public static let maxPerMessage = 10
    /// The most bytes in one attached file.
    public static let maxBytes = 25 * 1_024 * 1_024
    /// The longest side of a prepared image, in pixels.
    public static let maxImagePixels = 2_048

    /// The kind of attachment a file of `type` makes, or `nil` when it can't be attached.
    public static func kind(of type: UTType) -> AttachmentKind? {
        if type.conforms(to: .image) { return imageTypes.contains { type.conforms(to: $0) } ? .image : nil }
        return documentTypes.contains { type.conforms(to: $0) } ? .document : nil
    }

    /// The image formats that can be attached: HEIC, JPEG, PNG, GIF and WebP.
    public static let imageTypes: [UTType] = [.heic, .jpeg, .png, .gif, .webP]

    /// The document formats that can be attached.
    public static let documentTypes: [UTType] = {
        var types: [UTType] = [.pdf, .plainText, .sourceCode, .commaSeparatedText, .tabSeparatedText, .json, .rtf]
        types.append(UTType("net.daringfireball.markdown") ?? .plainText)
        for identifier in [
            "org.openxmlformats.wordprocessingml.document", "org.openxmlformats.spreadsheetml.sheet",
            "org.openxmlformats.presentationml.presentation",
        ] {
            if let type = UTType(identifier) { types.append(type) }
        }
        return types
    }()

    /// Every type the file importer should offer.
    public static var supportedTypes: [UTType] { imageTypes + documentTypes }
}
