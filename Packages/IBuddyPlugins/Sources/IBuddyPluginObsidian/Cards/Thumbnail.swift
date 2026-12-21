internal import Foundation
internal import ImageIO
internal import UniformTypeIdentifiers

extension ObsidianVault {
    /// A small JPEG of the picture at `path`, or the picture itself at most 1,600 px for the full-screen view.
    ///
    /// It is read when the card appears, not saved with the conversation.
    func thumbnail(of path: String, maxPixels: Int = 1_600) async -> Data? {
        guard let data = try? await data(of: path), let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
