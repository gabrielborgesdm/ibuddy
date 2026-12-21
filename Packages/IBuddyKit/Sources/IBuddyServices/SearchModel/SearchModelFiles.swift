internal import CryptoKit
public import Foundation

/// What `scripts/build-search-model.sh` writes next to the model, and what the app checks before it loads.
public struct SearchModelManifest: Sendable, Hashable, Codable {
    /// One Core ML package and the sequence lengths it accepts.
    public struct Package: Sendable, Hashable, Codable {
        public var file: String
        public var lengths: [Int]
    }

    public var model: String
    public var license: String
    public var dimensions: Int
    public var packages: [Package]
    public var special: BPETokenizer.Specials
    public var bytes: Int
    /// SHA-256 over every file but this one: see ``SearchModelFiles/treeHash(of:)``.
    public var sha256: String
    public var files: [String: String]
}

/// A folder holding the search model, the tokenizer files, the prompts and the probe vector.
public struct SearchModelFiles: Sendable, Hashable {
    /// The folder.
    public let directory: URL
    /// What the folder's `manifest.json` says.
    public let manifest: SearchModelManifest

    /// Why a folder can't be used.
    public enum Failure: Error, Sendable, Hashable {
        case missingManifest
        case missingFile(String)
        /// The folder's contents don't hash to what the manifest, or the app, expects.
        case hashMismatch
    }

    /// Opens a folder and checks it: every file the manifest lists is there and hashes to the listed value, and
    /// the folder as a whole hashes to ``SearchModelManifest/sha256`` and, when given, to `expectedSHA256`.
    ///
    /// - Parameters:
    ///   - directory: The folder that holds the model.
    ///   - expectedSHA256: The hash the app was built with. Development builds pass `nil`.
    /// - Throws: A ``Failure`` when a file is missing or its hash is not the one listed.
    public init(directory: URL, expectedSHA256: String? = nil) throws {
        guard let data = try? Data(contentsOf: directory.appending(path: "manifest.json")),
            let manifest = try? JSONDecoder().decode(SearchModelManifest.self, from: data)
        else { throw Failure.missingManifest }
        for name in ["vocab.tsv", "merges.tsv", "prompts.json", "probe.json"] {
            guard FileManager.default.fileExists(atPath: directory.appending(path: name).path) else {
                throw Failure.missingFile(name)
            }
        }
        for package in manifest.packages {
            guard FileManager.default.fileExists(atPath: directory.appending(path: package.file).path) else {
                throw Failure.missingFile(package.file)
            }
        }
        guard let (hash, files) = try? Self.treeHash(of: directory) else { throw Failure.hashMismatch }
        guard hash == manifest.sha256, files == manifest.files, expectedSHA256.map({ $0 == hash }) ?? true else {
            throw Failure.hashMismatch
        }
        self.directory = directory
        self.manifest = manifest
    }

    /// The hash of every file under `directory` except `manifest.json`: SHA-256 over, for each file in order of
    /// relative path, the path, a NUL, the file's SHA-256 in hex and a newline.
    ///
    /// The conversion script computes the same value.
    public static func treeHash(of directory: URL) throws -> (hash: String, files: [String: String]) {
        let root = BookmarkedFolder.canonicalPath(directory.path)
        var files: [String: String] = [:]
        guard
            let enumerator = FileManager.default.enumerator(
                at: URL(fileURLWithPath: root, isDirectory: true), includingPropertiesForKeys: [.isDirectoryKey])
        else { throw Failure.missingManifest }
        for case let url as URL in enumerator {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { continue }
            let relative = String(url.path.dropFirst(root.count + 1))
            if relative == "manifest.json" || relative.hasPrefix(".") || relative.contains("/.") { continue }
            files[relative] = try fileHash(url)
        }
        var digest = SHA256()
        for path in files.keys.sorted() { digest.update(data: Data("\(path)\0\(files[path] ?? "")\n".utf8)) }
        return (digest.finalize().map { String(format: "%02x", $0) }.joined(), files)
    }

    private static func fileHash(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var digest = SHA256()
        while let block = try handle.read(upToCount: 1 << 20), !block.isEmpty { digest.update(data: block) }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// The query and document prompts of the model card.
    func prompts() throws -> (query: String, document: String) {
        struct Prompts: Decodable {
            var query: String
            var document: String
        }
        let prompts = try JSONDecoder().decode(
            Prompts.self, from: Data(contentsOf: directory.appending(path: "prompts.json")))
        return (prompts.query, prompts.document)
    }

    /// The probe text and its reference vector from PyTorch.
    func probe() throws -> (text: String, vector: [Float]) {
        struct Probe: Decodable {
            var text: String
            var vector: [Float]
        }
        let probe = try JSONDecoder().decode(
            Probe.self, from: Data(contentsOf: directory.appending(path: "probe.json")))
        return (probe.text, probe.vector)
    }
}
