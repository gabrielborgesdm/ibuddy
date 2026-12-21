internal import Accelerate
@preconcurrency internal import CoreML
public import Foundation
public import IBuddyCore
public import IBuddyPluginSDK
internal import os

/// Which compute units the model may use.
public enum EmbedderComputeUnits: Sendable, Hashable {
    /// The Neural Engine, the GPU and the CPU.
    case all
    /// The GPU and the CPU, never the Neural Engine.
    case cpuAndGPU
}

/// Why the embedder can't run.
public enum EmbedderError: Error, Sendable, Hashable {
    /// The model's output on the probe text doesn't match the reference, on every compute unit tried.
    case selfCheckFailed
    /// The model returned something that isn't a vector.
    case badOutput
}

extension EmbedderError: UserFacingError {
    public var userMessageKey: String {
        switch self {
        case .selfCheckFailed: "error.embedder.selfCheck"
        case .badOutput: "error.embedder.badOutput"
        }
    }
}

/// EmbeddingGemma 2's text encoder on Core ML (ADR 0023).
///
/// The package is compiled once into `compiledDirectory` and reused until its hash changes. After every load the
/// embedder embeds a fixed probe text and compares it with the vector PyTorch gave: fp16 on the CPU alone degrades
/// silently (cosine 0.976), so a result under 0.999 reloads the model on the GPU (`.cpuAndGPU`), and when that
/// fails too, gives up and search stays words-only.
public actor GemmaEmbedder: Embedder {
    public nonisolated let identifier: String
    public nonisolated let dimensions: Int
    private let tokenizer: BPETokenizer
    private let queryPrompt: String
    private let documentPrompt: String
    private var models: [(lengths: [Int], model: MLModel)]
    private let logger = Logger(subsystem: "dev.ibuddy", category: "embedder")

    /// The cosine the probe must reach.
    static let probeThreshold: Float = 0.999

    /// Compiles (when needed), loads and checks the model in `files`.
    ///
    /// - Parameters:
    ///   - files: The checked model files.
    ///   - compiledDirectory: Where compiled models are kept between launches, in Application Support.
    ///   - computeUnits: The compute units to try, in order. The self-check decides whether one is usable.
    /// - Returns: The loaded embedder.
    /// - Throws: ``EmbedderError`` when no compute unit passes the self-check, or the error of the failed step.
    public static func load(
        files: SearchModelFiles, compiledDirectory: URL, computeUnits: [EmbedderComputeUnits] = [.all, .cpuAndGPU]
    ) async throws -> GemmaEmbedder {
        let tokenizer = try BPETokenizer(
            vocabulary: files.directory.appending(path: "vocab.tsv"),
            merges: files.directory.appending(path: "merges.tsv"), specials: files.manifest.special)
        let (queryPrompt, documentPrompt) = try files.prompts()
        let probe = try files.probe()
        let compiled = try await compile(files: files, into: compiledDirectory)
        var lastError: any Error = EmbedderError.selfCheckFailed
        for units in computeUnits {
            let configuration = MLModelConfiguration()
            configuration.computeUnits = units == .all ? .all : .cpuAndGPU
            do {
                let models = try compiled.map {
                    (lengths: $0.lengths, model: try MLModel(contentsOf: $0.url, configuration: configuration))
                }
                let embedder = GemmaEmbedder(
                    files: files, tokenizer: tokenizer, queryPrompt: queryPrompt, documentPrompt: documentPrompt,
                    models: models)
                let vector = try await embedder.vector(for: probe.text)
                guard Self.cosine(vector, probe.vector) >= probeThreshold else { throw EmbedderError.selfCheckFailed }
                return embedder
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private init(
        files: SearchModelFiles, tokenizer: BPETokenizer, queryPrompt: String, documentPrompt: String,
        models: [(lengths: [Int], model: MLModel)]
    ) {
        self.identifier = "embeddinggemma-2-int8-\(files.manifest.sha256.prefix(12))"
        self.dimensions = files.manifest.dimensions
        self.tokenizer = tokenizer
        self.queryPrompt = queryPrompt
        self.documentPrompt = documentPrompt
        self.models = models
    }

    // MARK: Embedding

    public func embed(queries: [String]) async throws -> [[Float]] {
        var out: [[Float]] = []
        for query in queries { out.append(try await vector(for: queryPrompt + query)) }
        return out
    }

    public func embed(documents: [(title: String, text: String)]) async throws -> [[Float]] {
        var out: [[Float]] = []
        for document in documents {
            let prompt = documentPrompt.replacingOccurrences(
                of: "none", with: document.title.isEmpty ? "none" : document.title)
            out.append(try await vector(for: prompt + document.text))
        }
        return out
    }

    /// The vector of `text` as the tokenizer and the model see it.
    ///
    /// The prompt is already part of `text`.
    func vector(for text: String) async throws -> [Float] {
        let longest = models.flatMap(\.lengths).max() ?? 512
        let ids = tokenizer.encode(text, maxLength: longest)
        guard
            let entry = models.first(where: { $0.lengths.contains { $0 >= ids.count } })
                ?? models.max(by: { ($0.lengths.max() ?? 0) < ($1.lengths.max() ?? 0) }),
            let length = entry.lengths.sorted().first(where: { $0 >= ids.count }) ?? entry.lengths.max()
        else { throw EmbedderError.badOutput }
        let inputIDs = try MLMultiArray(shape: [1, NSNumber(value: length)], dataType: .int32)
        let mask = try MLMultiArray(shape: [1, NSNumber(value: length)], dataType: .int32)
        for position in 0..<length {
            inputIDs[position] = NSNumber(value: position < ids.count ? ids[position] : Int32(tokenizer.specials.pad))
            mask[position] = NSNumber(value: position < ids.count ? 1 : 0)
        }
        let input = try MLDictionaryFeatureProvider(dictionary: ["input_ids": inputIDs, "attention_mask": mask])
        let output = try await entry.model.prediction(from: input)
        guard let array = output.featureValue(for: "embedding")?.multiArrayValue, array.count >= dimensions else {
            throw EmbedderError.badOutput
        }
        var vector = (0..<dimensions).map { array[$0].floatValue }
        // The model normalizes, but fp16 leaves a little error: bring the length back to 1.
        var norm: Float = 0
        vDSP_svesq(vector, 1, &norm, vDSP_Length(vector.count))
        norm = norm.squareRoot()
        if norm > 0 { vector = vector.map { $0 / norm } }
        return vector
    }

    static func cosine(_ lhs: [Float], _ rhs: [Float]) -> Float {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return 0 }
        var dot: Float = 0
        var left: Float = 0
        var right: Float = 0
        vDSP_dotpr(lhs, 1, rhs, 1, &dot, vDSP_Length(lhs.count))
        vDSP_svesq(lhs, 1, &left, vDSP_Length(lhs.count))
        vDSP_svesq(rhs, 1, &right, vDSP_Length(rhs.count))
        let norm = left.squareRoot() * right.squareRoot()
        return norm > 0 ? dot / norm : 0
    }

    // MARK: Compiling

    /// Compiles each package once and keeps the result next to a marker holding the folder's hash.
    private static func compile(
        files: SearchModelFiles, into directory: URL
    ) async throws -> [(lengths: [Int], url: URL)] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var out: [(lengths: [Int], url: URL)] = []
        for package in files.manifest.packages {
            let target = directory.appending(path: "\(files.manifest.sha256.prefix(16))-\(package.file).mlmodelc")
            if !FileManager.default.fileExists(atPath: target.path) {
                let temporary = try await MLModel.compileModel(at: files.directory.appending(path: package.file))
                // A model compiled for an older hash is no longer needed.
                for stale
                    in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil))
                    ?? []
                where stale.pathExtension == "mlmodelc"
                    && stale.lastPathComponent.hasSuffix("-\(package.file).mlmodelc")
                {
                    try? FileManager.default.removeItem(at: stale)
                }
                try FileManager.default.moveItem(at: temporary, to: target)
            }
            out.append((package.lengths, target))
        }
        return out
    }
}

extension GemmaEmbedder {
    /// Whether every package of `files` is already compiled into `compiledDirectory`.
    public static func isCompiled(files: SearchModelFiles, compiledDirectory: URL) -> Bool {
        files.manifest.packages.allSatisfy {
            FileManager.default.fileExists(
                atPath: compiledDirectory.appending(path: "\(files.manifest.sha256.prefix(16))-\($0.file).mlmodelc")
                    .path)
        }
    }
}
