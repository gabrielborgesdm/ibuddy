import Foundation
import IBuddyPluginSDK
import Testing

@testable import IBuddyPluginObsidian

/// Regression for Try it round 2: a chat photo is named "Photo 1", so the original was saved with no extension and
/// Obsidian took `![[Photo 1]]` for a link to a note that doesn't exist.
@Suite("save_to_vault file names")
struct SaveToVaultNamingTests {
    private func file(_ name: String, _ type: String, original: Bool = true) -> ConversationFile {
        ConversationFile(id: UUID(), name: name, typeIdentifier: type, size: 10, isOriginal: original)
    }

    private let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    private let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 0, 0x10])

    @Test func aPhotoWithoutAnExtensionTakesItFromItsBytes() {
        let parts = SaveToVaultTool.nameParts(of: file("Photo 1", "public.jpeg"), data: png)
        #expect(parts.base == "Photo 1")
        #expect(parts.ext == "png")
    }

    @Test func withoutBytesTheTypeGivesTheExtension() {
        #expect(SaveToVaultTool.nameParts(of: file("Photo 1", "public.png"), data: nil).ext == "png")
        #expect(SaveToVaultTool.nameParts(of: file("Photo 1", "public.heic"), data: nil).ext == "heic")
    }

    @Test func anExtensionThatMatchesTheBytesIsKept() {
        #expect(SaveToVaultTool.nameParts(of: file("IMG_1.JPG", "public.jpeg"), data: jpeg).ext == "JPG")
        #expect(
            SaveToVaultTool.nameParts(of: file("scan.pdf", "com.adobe.pdf"), data: Data("%PDF-1.7".utf8)).ext == "pdf")
    }

    @Test func aPreparedCopyFollowsItsBytes() {
        #expect(
            SaveToVaultTool.nameParts(of: file("IMG_1.heic", "public.heic", original: false), data: jpeg).ext == "jpg")
    }

    @Test func anOriginalKeepsItsOwnExtensionWhateverTheBytesSay() {
        let m4a = Data([0, 0, 0, 0x20] + Array("ftypM4A ".utf8))
        let avif = Data([0, 0, 0, 0x20] + Array("ftypavif".utf8))
        #expect(SaveToVaultTool.nameParts(of: file("voice.m4a", "com.apple.m4a-audio"), data: m4a).ext == "m4a")
        #expect(SaveToVaultTool.nameParts(of: file("pic.avif", "public.avif"), data: avif).ext == "avif")
        // The bytes of an original don't rename it: only an empty extension, or a prepared copy, follows them.
        #expect(SaveToVaultTool.nameParts(of: file("shot.jpeg", "public.jpeg"), data: png).ext == "jpeg")
        #expect(SaveToVaultTool.nameParts(of: file("Photo 1", "public.jpeg"), data: png).ext == "png")
    }

    @Test func theFormatsAChatCarriesAreRecognisedAndAnUnknownBrandIsNot() {
        func ftyp(_ brand: String) -> Data { Data([0, 0, 0, 0x20] + Array("ftyp".utf8) + Array(brand.utf8)) }
        #expect(FileTypeSniffer.fileExtension(of: ftyp("avif")) == "avif")
        #expect(FileTypeSniffer.fileExtension(of: ftyp("avis")) == "avif")
        #expect(FileTypeSniffer.fileExtension(of: ftyp("M4A ")) == "m4a")
        #expect(FileTypeSniffer.fileExtension(of: ftyp("heic")) == "heic")
        #expect(FileTypeSniffer.fileExtension(of: ftyp("qt  ")) == "mov")
        #expect(FileTypeSniffer.fileExtension(of: ftyp("isom")) == "mp4")
        #expect(FileTypeSniffer.fileExtension(of: ftyp("zzzz")) == nil, "An unknown brand is not guessed as mp4")
        #expect(FileTypeSniffer.fileExtension(of: Data()) == nil)
    }

    @Test func withoutBytesTheSniffedTypeNamesTheFileAsTheBytesWill() {
        var photo = file("Photo 1", "public.jpeg")
        photo = ConversationFile(
            id: photo.id, name: photo.name, typeIdentifier: photo.typeIdentifier, size: 10,
            originalTypeIdentifier: FileTypeSniffer.typeIdentifier(of: png))
        #expect(SaveToVaultTool.nameParts(of: photo, data: nil) == SaveToVaultTool.nameParts(of: photo, data: png))
        #expect(SaveToVaultTool.nameParts(of: photo, data: nil).ext == "png")
    }

    @Test func anEmbedOfASavedPhotoNamesItsExtension() {
        let parts = SaveToVaultTool.nameParts(of: file("Photo 1", "public.jpeg"), data: png)
        let name = parts.base + "." + parts.ext
        #expect(
            SaveToVaultTool.embed(name, at: name, settings: VaultSettings(), others: []) == "![[Photo 1.png]]")
    }
}
