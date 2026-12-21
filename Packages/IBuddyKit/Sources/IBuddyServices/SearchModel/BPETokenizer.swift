public import Foundation
internal import Synchronization

/// A byte-level BPE tokenizer for EmbeddingGemma 2, with no dependency.
///
/// The vocabulary and merges are two files keyed on hex-encoded UTF-8 bytes. Foundation's JSON and `String`
/// keys collapse entries that differ only by invisible characters (431 of 1,086 texts matched before this was
/// done), so every key here is a sequence of bytes. Spaces become `▁`, unknown characters fall back to one
/// `<0xXX>` token per byte, and the sequence is wrapped in `<bos>` and `<eos>`.
///
/// Merging keeps the symbols in a linked list and the candidate pairs in a heap ordered by merge rank and then
/// position, so each step merges the lowest rank, leftmost first, as the reference tokenizer does, in
/// `O(n log n)` instead of `O(n²)`. Recent results are cached.
public final class BPETokenizer: Sendable {
    /// The special token ids.
    public struct Specials: Sendable, Hashable, Codable {
        public var bos: Int
        public var eos: Int
        public var pad: Int

        /// Creates the ids.
        public init(bos: Int = 2, eos: Int = 1, pad: Int = 0) {
            self.bos = bos
            self.eos = eos
            self.pad = pad
        }
    }

    private struct Merge {
        var rank: Int32
        var merged: Int32
    }

    private let idsByBytes: [[UInt8]: Int32]
    /// Merge for a pair of token ids, keyed `left << 32 | right`.
    private let merges: [UInt64: Merge]
    private let byteFallback: [Int32]
    private let unknown: Int32
    /// The special token ids.
    public let specials: Specials
    private let cache = Mutex<[String: [Int32]]>([:])
    private static let cacheLimit = 512

    /// Reads the tokenizer files written by `scripts/build-search-model.sh`.
    public init(vocabulary: URL, merges mergesFile: URL, specials: Specials = Specials()) throws {
        let vocabulary = try Data(contentsOf: vocabulary)
        var ids: [[UInt8]: Int32] = [:]
        ids.reserveCapacity(270_000)
        Self.forEachLine(vocabulary) { line in
            guard let tab = line.firstIndex(of: 9), let text = String(bytes: line[..<tab], encoding: .utf8),
                let id = Int32(text)
            else { return }
            ids[Self.decodeHex(line[(tab + 1)...])] = id
        }
        var table: [UInt64: Merge] = [:]
        table.reserveCapacity(520_000)
        var rank: Int32 = 0
        Self.forEachLine(try Data(contentsOf: mergesFile)) { line in
            defer { rank += 1 }
            guard let tab = line.firstIndex(of: 9) else { return }
            let left = Self.decodeHex(line[..<tab])
            let right = Self.decodeHex(line[(tab + 1)...])
            guard let leftID = ids[left], let rightID = ids[right], let merged = ids[left + right] else { return }
            table[UInt64(UInt32(bitPattern: leftID)) << 32 | UInt64(UInt32(bitPattern: rightID))] = Merge(
                rank: rank, merged: merged)
        }
        self.idsByBytes = ids
        self.merges = table
        self.byteFallback = (0..<256).map { ids[Array(String(format: "<0x%02X>", $0).utf8)] ?? Int32(specials.pad) }
        self.unknown = ids[Array("<unk>".utf8)] ?? 3
        self.specials = specials
    }

    /// The token ids of `text`, with `<bos>` first and `<eos>` last, at most `maxLength` in all.
    public func encode(_ text: String, maxLength: Int = 512) -> [Int32] {
        let key = "\(maxLength)\u{1F}" + text
        if let hit = cache.withLock({ $0[key] }) { return hit }
        var symbols: [Int32] = []
        symbols.reserveCapacity(text.utf8.count)
        for scalar in text.unicodeScalars {
            let character = scalar == " " ? "\u{2581}" : String(scalar)
            if let id = idsByBytes[Array(character.utf8)] {
                symbols.append(id)
            } else {
                // Unknown character: one byte token per byte.
                symbols.append(contentsOf: character.utf8.map { byteFallback[Int($0)] })
            }
        }
        var ids = merge(symbols)
        if ids.count > maxLength - 2 { ids = Array(ids.prefix(max(maxLength - 2, 0))) }
        let result = [Int32(specials.bos)] + ids + [Int32(specials.eos)]
        cache.withLock { cache in
            if cache.count >= Self.cacheLimit { cache.removeAll(keepingCapacity: true) }
            cache[key] = result
        }
        return result
    }

    // MARK: Merging

    private struct Candidate: Comparable {
        var rank: Int32
        var left: Int
        var right: Int
        var leftID: Int32
        var rightID: Int32

        static func < (lhs: Self, rhs: Self) -> Bool {
            lhs.rank != rhs.rank ? lhs.rank < rhs.rank : lhs.left < rhs.left
        }
    }

    private func merge(_ input: [Int32]) -> [Int32] {
        let count = input.count
        guard count > 1 else { return input }
        var ids = input
        var previous = Array(-1..<(count - 1))
        var next = Array(1...count)
        next[count - 1] = -1
        var alive = [Bool](repeating: true, count: count)
        var heap = Heap<Candidate>()

        func push(_ left: Int) {
            let right = next[left]
            guard right >= 0,
                let merge = merges[UInt64(UInt32(bitPattern: ids[left])) << 32 | UInt64(UInt32(bitPattern: ids[right]))]
            else { return }
            heap.insert(
                Candidate(rank: merge.rank, left: left, right: right, leftID: ids[left], rightID: ids[right]))
        }
        for position in 0..<(count - 1) { push(position) }

        while let best = heap.popMin() {
            // A candidate is stale when either side has changed since it was pushed.
            guard alive[best.left], alive[best.right], next[best.left] == best.right, ids[best.left] == best.leftID,
                ids[best.right] == best.rightID,
                let merge = merges[
                    UInt64(UInt32(bitPattern: best.leftID)) << 32 | UInt64(UInt32(bitPattern: best.rightID))]
            else { continue }
            ids[best.left] = merge.merged
            alive[best.right] = false
            next[best.left] = next[best.right]
            if next[best.right] >= 0 { previous[next[best.right]] = best.left }
            if previous[best.left] >= 0 { push(previous[best.left]) }
            push(best.left)
        }
        var out: [Int32] = []
        var position = 0
        while position >= 0 && position < count {
            out.append(ids[position])
            position = next[position]
        }
        return out
    }

    // MARK: Files

    private static func forEachLine(_ data: Data, _ body: (ArraySlice<UInt8>) -> Void) {
        let bytes = [UInt8](data)
        var start = 0
        for (index, byte) in bytes.enumerated() where byte == 10 {
            body(bytes[start..<index])
            start = index + 1
        }
        if start < bytes.count { body(bytes[start...]) }
    }

    private static func decodeHex(_ hex: ArraySlice<UInt8>) -> [UInt8] {
        func nibble(_ byte: UInt8) -> UInt8 { byte <= 57 ? byte - 48 : byte - 87 }
        var out: [UInt8] = []
        out.reserveCapacity(hex.count / 2)
        var index = hex.startIndex
        while index + 1 < hex.endIndex {
            out.append(nibble(hex[index]) << 4 | nibble(hex[index + 1]))
            index += 2
        }
        return out
    }
}

/// A binary min-heap.
private struct Heap<Element: Comparable> {
    private var items: [Element] = []

    mutating func insert(_ element: Element) {
        items.append(element)
        var child = items.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard items[child] < items[parent] else { break }
            items.swapAt(child, parent)
            child = parent
        }
    }

    mutating func popMin() -> Element? {
        guard let first = items.first else { return nil }
        let last = items.removeLast()
        if !items.isEmpty {
            items[0] = last
            var parent = 0
            while true {
                let left = 2 * parent + 1
                let right = left + 1
                var smallest = parent
                if left < items.count, items[left] < items[smallest] { smallest = left }
                if right < items.count, items[right] < items[smallest] { smallest = right }
                if smallest == parent { break }
                items.swapAt(parent, smallest)
                parent = smallest
            }
        }
        return first
    }
}
