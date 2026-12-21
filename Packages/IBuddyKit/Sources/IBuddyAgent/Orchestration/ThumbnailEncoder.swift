internal import Foundation
internal import IBuddyCore
internal import IBuddyPluginSDK
internal import IBuddyServices
internal import ImageIO
internal import UniformTypeIdentifiers

/// Makes the small pictures a confirmation shows.
enum ThumbnailEncoder {
    /// A small JPEG of an image attachment, or `nil` when there is none.
    ///
    /// Decoding and encoding take a while, so this runs off the Orchestrator's actor.
    @concurrent
    static func jpeg(of attachment: InputAttachment, in store: any AttachmentStore) async -> Data? {
        guard let image = await store.thumbnail(for: attachment, maxPixelSize: 160) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
