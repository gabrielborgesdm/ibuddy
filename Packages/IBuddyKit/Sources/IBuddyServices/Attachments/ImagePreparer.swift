public import Foundation
internal import IBuddyCore
internal import ImageIO
internal import UniformTypeIdentifiers

/// An image ready to be kept and sent.
public struct PreparedImage: Sendable, Hashable {
    /// The encoded image: JPEG, or PNG when the picture has transparency.
    public let data: Data
    /// `image/jpeg` or `image/png`.
    public let mediaType: String
    /// `jpg` or `png`.
    public let fileExtension: String
    /// The width in pixels.
    public let width: Int
    /// The height in pixels.
    public let height: Int
}

/// Why an image couldn't be prepared.
public enum ImagePreparationError: Error, Sendable, Hashable {
    /// The data isn't an image the system can read.
    case unreadable
    /// The image couldn't be written again.
    case encodingFailed
}

/// Downscales images and writes them again without any metadata.
///
/// The longest side is at most `AttachmentLimits.maxImagePixels`. The new file is written from the decoded
/// pixels and copies no property dictionary, so location, camera and other EXIF, TIFF and IPTC data are gone
/// before the copy is stored or sent. A GIF keeps its first frame.
public struct ImagePreparer: Sendable {
    /// JPEG quality of the stored copy.
    static let jpegQuality = 0.85

    /// Creates a preparer.
    public init() {}

    /// Prepares the image in `data`.
    public func prepare(_ data: Data) throws -> PreparedImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw ImagePreparationError.unreadable
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: AttachmentLimits.maxImagePixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ImagePreparationError.unreadable
        }
        let hasAlpha = Self.hasTransparency(image)
        let type = hasAlpha ? UTType.png : UTType.jpeg
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else {
            throw ImagePreparationError.encodingFailed
        }
        // No properties from the source: only the encoder's own settings.
        let properties: [CFString: Any] =
            hasAlpha ? [:] : [kCGImageDestinationLossyCompressionQuality: Self.jpegQuality]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImagePreparationError.encodingFailed }
        return PreparedImage(
            data: output as Data, mediaType: hasAlpha ? "image/png" : "image/jpeg",
            fileExtension: hasAlpha ? "png" : "jpg",
            width: image.width, height: image.height)
    }

    /// Whether the image's metadata says where it was taken.
    public static func hasLocation(in data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return false }
        return properties[kCGImagePropertyGPSDictionary] != nil
    }

    private static func hasTransparency(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: false
        default: true
        }
    }
}
