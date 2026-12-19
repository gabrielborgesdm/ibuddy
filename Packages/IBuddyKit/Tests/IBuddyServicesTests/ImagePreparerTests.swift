import CoreGraphics
import Foundation
import IBuddyCore
import IBuddyTestSupport
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import IBuddyServices

/// Builds image files for tests, with the metadata a phone photo has.
enum TestImages {
    static func make(
        width: Int, height: Int, type: UTType = .jpeg, alpha: Bool = false, withMetadata: Bool = false
    ) throws -> Data {
        let info = alpha ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: alpha ? 0.5 : 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [:]
        if withMetadata {
            properties[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: 59.33, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 18.06, kCGImagePropertyGPSLongitudeRef: "E",
            ]
            properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifUserComment: "private note"]
            properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFMake: "Camera Co"]
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }

    static func properties(of data: Data) throws -> [String: Any] {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
    }

    static func size(of data: Data) throws -> (width: Int, height: Int) {
        let properties = try properties(of: data)
        return (properties["PixelWidth"] as? Int ?? 0, properties["PixelHeight"] as? Int ?? 0)
    }
}

@Suite("Image preparation")
struct ImagePreparerTests {
    @Test(.spec("security/location-is-removed-from-a-photo"))
    func locationIsRemoved() throws {
        let photo = try TestImages.make(width: 800, height: 600, withMetadata: true)
        let before = try TestImages.properties(of: photo)
        try #require(before["{GPS}"] != nil, "The fixture carries a location, or this test proves nothing")

        let prepared = try ImagePreparer().prepare(photo)

        let after = try TestImages.properties(of: prepared.data)
        #expect(after["{GPS}"] == nil, "The stored copy has no location")
        #expect((after["{TIFF}"] as? [String: Any])?["Make"] == nil, "...no camera make")
        #expect((after["{Exif}"] as? [String: Any])?["UserComment"] == nil, "...and no EXIF comment")
        // Latin-1 reads any bytes, so the search covers the whole binary file.
        #expect(!(String(bytes: prepared.data, encoding: .isoLatin1) ?? "").contains("private note"))
    }

    @Test(.spec("chat-attachments/large-photo-is-downscaled"))
    func largePhotoIsDownscaled() throws {
        let photo = try TestImages.make(width: 4032, height: 3024)

        let prepared = try ImagePreparer().prepare(photo)

        let size = try TestImages.size(of: prepared.data)
        #expect(max(size.width, size.height) == AttachmentLimits.maxImagePixels)
        #expect(size.width == 2048 && size.height == 1536, "The aspect ratio is kept")
        #expect(prepared.width == size.width && prepared.mediaType == "image/jpeg")
    }

    @Test("a small image is not enlarged")
    func smallImageIsKept() throws {
        let prepared = try ImagePreparer().prepare(try TestImages.make(width: 300, height: 200))
        let size = try TestImages.size(of: prepared.data)
        #expect(size.width == 300 && size.height == 200)
    }

    @Test("an image with transparency stays a PNG")
    func alphaStaysPNG() throws {
        let prepared = try ImagePreparer().prepare(try TestImages.make(width: 64, height: 64, type: .png, alpha: true))
        #expect(prepared.mediaType == "image/png" && prepared.fileExtension == "png")
    }

    @Test("a GIF becomes a still image of its first frame")
    func gifFirstFrame() throws {
        let prepared = try ImagePreparer().prepare(try TestImages.make(width: 50, height: 40, type: .gif))
        #expect(prepared.mediaType == "image/jpeg" || prepared.mediaType == "image/png")
        #expect(try TestImages.size(of: prepared.data).width == 50)
    }

    @Test("data that isn't an image is rejected")
    func notAnImage() {
        #expect(throws: ImagePreparationError.unreadable) { try ImagePreparer().prepare(Data("hello".utf8)) }
    }
}
