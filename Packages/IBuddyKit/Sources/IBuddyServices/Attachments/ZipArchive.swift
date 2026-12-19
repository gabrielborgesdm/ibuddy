internal import Compression
internal import Foundation

/// A read-only view of a ZIP archive held in memory.
///
/// It reads the central directory and inflates single entries on request. Names are only looked up, never
/// written to disk. Entries that would expand too far are refused before anything is inflated.
struct ZipArchive {
    /// The most bytes all entries may expand to.
    static let maxTotalUncompressed = 50 * 1_024 * 1_024
    /// The largest inflated size to compressed size an entry may have, for entries above ``ratioFloor``.
    static let maxRatio = 100
    /// Entries at or below this inflated size aren't checked against ``maxRatio``: small XML parts compress well.
    static let ratioFloor = 1_024 * 1_024

    struct Entry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private let data: Data
    private let entries: [String: Entry]
    /// Bytes inflated so far, across every read, so reading the same entry again and again still stops at
    /// ``maxTotalUncompressed``.
    private let inflated = InflatedTotal()

    private final class InflatedTotal {
        var bytes = 0
    }

    /// Every entry name, for finding parts by prefix.
    var names: [String] { Array(entries.keys) }

    init(_ source: Data) throws {
        let data = Data(source)  // starts at index 0, whatever slice it came from
        self.data = data
        // An OLE compound file is how Office stores a password-protected document.
        if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) { throw DocumentExtractionError.encrypted }
        guard let directory = Self.findEndOfCentralDirectory(in: data) else { throw DocumentExtractionError.unreadable }
        var found: [String: Entry] = [:]
        var offset = directory.offset
        var total = 0
        for _ in 0..<directory.count {
            guard offset + 46 <= data.count, data.u32(at: offset) == 0x0201_4B50 else {
                throw DocumentExtractionError.unreadable
            }
            let flags = data.u16(at: offset + 8)
            let method = data.u16(at: offset + 10)
            let compressed = Int(data.u32(at: offset + 20))
            let uncompressed = Int(data.u32(at: offset + 24))
            let nameLength = Int(data.u16(at: offset + 28))
            let extraLength = Int(data.u16(at: offset + 30))
            let commentLength = Int(data.u16(at: offset + 32))
            let localOffset = Int(data.u32(at: offset + 42))
            guard offset + 46 + nameLength <= data.count else { throw DocumentExtractionError.unreadable }
            if flags & 0x1 != 0 { throw DocumentExtractionError.encrypted }
            if compressed == 0xFFFF_FFFF || uncompressed == 0xFFFF_FFFF || localOffset == 0xFFFF_FFFF {
                throw DocumentExtractionError.unsupported  // ZIP64: far larger than anything we read
            }
            total += uncompressed
            if total > Self.maxTotalUncompressed { throw DocumentExtractionError.tooLarge }
            if uncompressed > Self.ratioFloor && uncompressed / max(compressed, 1) > Self.maxRatio {
                throw DocumentExtractionError.tooLarge
            }
            let nameBytes = data.subdata(in: (offset + 46)..<(offset + 46 + nameLength))
            // Names that climb out of the archive are never looked up, so nothing can ask for them. A name that
            // isn't UTF-8 can't be one of the parts a reader asks for, so it is left out too.
            if let name = String(bytes: nameBytes, encoding: .utf8),
                !name.split(separator: "/").contains("..") && !name.hasPrefix("/")
            {
                found[name] = Entry(
                    name: name, method: method, compressedSize: compressed, uncompressedSize: uncompressed,
                    localHeaderOffset: localOffset)
            }
            offset += 46 + nameLength + extraLength + commentLength
        }
        self.entries = found
    }

    /// The inflated bytes of `name`, or `nil` when the archive has no such entry.
    ///
    /// - Throws: ``DocumentExtractionError/tooLarge`` once all reads together would inflate more than
    ///   ``maxTotalUncompressed``.
    func contents(of name: String) throws -> Data? {
        guard let entry = entries[name] else { return nil }
        inflated.bytes += entry.uncompressedSize
        if inflated.bytes > Self.maxTotalUncompressed { throw DocumentExtractionError.tooLarge }
        let header = entry.localHeaderOffset
        guard header + 30 <= data.count, data.u32(at: header) == 0x0403_4B50 else {
            throw DocumentExtractionError.unreadable
        }
        let start = header + 30 + Int(data.u16(at: header + 26)) + Int(data.u16(at: header + 28))
        let end = start + entry.compressedSize
        guard start >= 0, end <= data.count else { throw DocumentExtractionError.unreadable }
        let stored = data.subdata(in: start..<end)
        switch entry.method {
        case 0:
            guard stored.count == entry.uncompressedSize else { throw DocumentExtractionError.unreadable }
            return stored
        case 8:
            return try Self.inflate(stored, expecting: entry.uncompressedSize)
        default:
            throw DocumentExtractionError.unsupported
        }
    }

    // MARK: Pieces

    private static func inflate(_ compressed: Data, expecting size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        var output = Data(count: size)
        let written = output.withUnsafeMutableBytes { destination in
            compressed.withUnsafeBytes { source in
                guard let destinationBase = destination.bindMemory(to: UInt8.self).baseAddress,
                    let sourceBase = source.bindMemory(to: UInt8.self).baseAddress
                else { return 0 }
                // Apple's COMPRESSION_ZLIB is raw deflate, which is what a ZIP entry holds.
                return compression_decode_buffer(
                    destinationBase, size, sourceBase, compressed.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw DocumentExtractionError.unreadable }
        return output
    }

    private static func findEndOfCentralDirectory(in data: Data) -> (offset: Int, count: Int)? {
        guard data.count >= 22 else { return nil }
        let earliest = max(0, data.count - 22 - 65_535)
        var position = data.count - 22
        while position >= earliest {
            if data.u32(at: position) == 0x0605_4B50 {
                let count = Int(data.u16(at: position + 10))
                let offset = Int(data.u32(at: position + 16))
                guard offset < data.count else { return nil }
                return (offset, count)
            }
            position -= 1
        }
        return nil
    }
}

extension Data {
    fileprivate func u16(at offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= count else { return 0 }
        return UInt16(self[startIndex + offset]) | UInt16(self[startIndex + offset + 1]) << 8
    }

    fileprivate func u32(at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= count else { return 0 }
        return UInt32(u16(at: offset)) | UInt32(u16(at: offset + 2)) << 16
    }
}
