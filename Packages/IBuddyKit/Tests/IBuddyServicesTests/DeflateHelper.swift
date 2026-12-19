import Compression
import Foundation

/// Raw deflate, as a ZIP entry stores it, for building test archives.
enum DeflateHelper {
    static func deflate(_ data: Data) -> Data {
        let capacity = data.count + data.count / 10 + 1_024
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                guard let target = destination.bindMemory(to: UInt8.self).baseAddress,
                    let input = source.bindMemory(to: UInt8.self).baseAddress
                else { return 0 }
                return compression_encode_buffer(target, capacity, input, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        return output.prefix(written)
    }
}
