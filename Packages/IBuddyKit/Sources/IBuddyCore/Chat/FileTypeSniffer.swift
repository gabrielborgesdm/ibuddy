public import Foundation

/// What a file's first bytes say it is, for the formats a chat carries.
///
/// The platform reads a stored original's first bytes with this when it lists a conversation's files, and a tool that
/// saves the file reads the same bytes with it after approval, so the name a confirmation shows is the name written.
public enum FileTypeSniffer {
    /// A format the first bytes identify.
    public struct Kind: Sendable, Hashable {
        /// The uniform type identifier, such as `public.png`.
        public let typeIdentifier: String
        /// The file extension saved files get, such as `png` (`jpg` for JPEG).
        public let fileExtension: String
    }

    /// How many bytes ``kind(of:)`` looks at.
    public static let headLength = 12

    private static let png = Kind(typeIdentifier: "public.png", fileExtension: "png")
    private static let jpeg = Kind(typeIdentifier: "public.jpeg", fileExtension: "jpg")
    private static let gif = Kind(typeIdentifier: "com.compuserve.gif", fileExtension: "gif")
    private static let pdf = Kind(typeIdentifier: "com.adobe.pdf", fileExtension: "pdf")
    private static let webp = Kind(typeIdentifier: "org.webmproject.webp", fileExtension: "webp")
    private static let heic = Kind(typeIdentifier: "public.heic", fileExtension: "heic")
    private static let avif = Kind(typeIdentifier: "public.avif", fileExtension: "avif")
    private static let mov = Kind(typeIdentifier: "com.apple.quicktime-movie", fileExtension: "mov")
    private static let mp4 = Kind(typeIdentifier: "public.mpeg-4", fileExtension: "mp4")
    private static let m4a = Kind(typeIdentifier: "com.apple.m4a-audio", fileExtension: "m4a")

    private static let heicBrands: Set<String> = ["heic", "heix", "hevc", "heim", "heis", "mif1", "msf1"]
    private static let mp4Brands: Set<String> = [
        "isom", "iso2", "iso4", "iso5", "iso6", "mp41", "mp42", "avc1", "dash", "M4V ", "mmp4",
    ]

    /// The format of a file with these first bytes, or `nil` when it isn't one this knows.
    ///
    /// An `ftyp` box with a brand this doesn't know is `nil`, never a guess.
    public static func kind(of data: Data) -> Kind? {
        let bytes = [UInt8](data.prefix(headLength))
        func starts(_ prefix: [UInt8], at offset: Int = 0) -> Bool {
            bytes.count >= offset + prefix.count && Array(bytes[offset..<offset + prefix.count]) == prefix
        }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return png }
        if starts([0xFF, 0xD8, 0xFF]) { return jpeg }
        if starts(Array("GIF8".utf8)) { return gif }
        if starts(Array("%PDF".utf8)) { return pdf }
        if starts(Array("RIFF".utf8)), starts(Array("WEBP".utf8), at: 8) { return webp }
        if starts(Array("ftyp".utf8), at: 4), bytes.count >= 12 {
            return boxKind(brand: String(bytes: bytes[8..<12], encoding: .isoLatin1) ?? "")
        }
        return nil
    }

    /// The format of an `ftyp` box by its brand, or `nil` for a brand this doesn't know.
    private static func boxKind(brand: String) -> Kind? {
        if heicBrands.contains(brand) { return heic }
        if brand == "avif" || brand == "avis" { return avif }
        if brand == "M4A " { return m4a }
        if brand.hasPrefix("qt") { return mov }
        return mp4Brands.contains(brand) ? mp4 : nil
    }

    /// The extension for a file with these first bytes, or `nil`.
    public static func fileExtension(of data: Data) -> String? { kind(of: data)?.fileExtension }

    /// The type identifier for a file with these first bytes, or `nil`.
    public static func typeIdentifier(of data: Data) -> String? { kind(of: data)?.typeIdentifier }

    /// The extension for a type identifier this knows, so a preview names a file as its bytes will.
    public static func fileExtension(forTypeIdentifier identifier: String) -> String? {
        [png, jpeg, gif, pdf, webp, heic, avif, mov, mp4, m4a].first { $0.typeIdentifier == identifier }?.fileExtension
    }
}
