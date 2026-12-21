import Foundation
import Testing
import os

@testable import IBuddyServices

/// The model and tokenizer files are built by `scripts/build-search-model.sh` into `Config/SearchModel/` and never
/// committed, so these tests run where that folder exists (a developer's Mac) and are skipped elsewhere.
private let modelDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "Config/SearchModel")
private let timings = Logger(subsystem: "dev.ibuddy.tests", category: "search-model")
private let hasModel = FileManager.default.fileExists(atPath: modelDirectory.appending(path: "manifest.json").path)

@Suite("Search model", .serialized)
struct SearchModelTests {
    private struct FixtureEntry: Decodable {
        var text: String
        var ids: [Int32]
    }

    @Test("token ids match the Hugging Face tokenizer for the fixture texts", .enabled(if: hasModel))
    func tokenizerParity() throws {
        let fixtureURL = try #require(Bundle.module.url(forResource: "tokenizer-fixture", withExtension: "json"))
        let fixture = try JSONDecoder().decode([FixtureEntry].self, from: Data(contentsOf: fixtureURL))
        #expect(fixture.count >= 20)
        let tokenizer = try BPETokenizer(
            vocabulary: modelDirectory.appending(path: "vocab.tsv"),
            merges: modelDirectory.appending(path: "merges.tsv"))
        for entry in fixture {
            #expect(
                tokenizer.encode(entry.text, maxLength: 512) == entry.ids, "ids differ for: \(entry.text.prefix(60))")
        }
    }

    @Test("a vocabulary entry that differs only by an invisible character stays distinct", .enabled(if: hasModel))
    func byteKeysKeepInvisibleCharacters() throws {
        let tokenizer = try BPETokenizer(
            vocabulary: modelDirectory.appending(path: "vocab.tsv"),
            merges: modelDirectory.appending(path: "merges.tsv"))
        #expect(tokenizer.encode("#") != tokenizer.encode("\u{FEFF}#"))
    }

    @Test(
        "the built model embeds the probe text at cosine 0.999 or better and ranks by meaning",
        .enabled(if: hasModel),
        .spec("knowledge/reworded-question-finds-the-passage"),
        .spec("knowledge/question-in-another-language-than-the-note"))
    func embedderSelfCheckAndMeaning() async throws {
        let files = try SearchModelFiles(directory: modelDirectory)
        let compiled = FileManager.default.temporaryDirectory.appending(path: "compiled-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: compiled) }
        let started = ContinuousClock.now
        // Loading runs the probe self-check and throws below 0.999.
        let embedder = try await GemmaEmbedder.load(files: files, compiledDirectory: compiled)
        timings.info("first load including compile: \((ContinuousClock.now - started).description)")
        let reloaded = ContinuousClock.now
        _ = try await GemmaEmbedder.load(files: files, compiledDirectory: compiled)
        timings.info("later load: \((ContinuousClock.now - reloaded).description)")

        let probe = try files.probe()
        let vector = try await embedder.vector(for: probe.text)
        #expect(GemmaEmbedder.cosine(vector, probe.vector) >= 0.999)
        #expect(vector.count == 768)

        let query = try await embedder.embed(queries: ["when do I come back from the trip?"])[0]
        let documents = try await embedder.embed(documents: [
            (title: "Lisbon trip", text: "The return flight is on 14 March, leaving at noon."),
            (title: "Recipes", text: "Tomato sauce with basil and garlic, simmer for twenty minutes."),
        ])
        #expect(GemmaEmbedder.cosine(query, documents[0]) > GemmaEmbedder.cosine(query, documents[1]))
        // A question in another language than the note finds it too, both ways round.
        let portuguese = try await embedder.embed(queries: ["quando eu volto da viagem?"])[0]
        #expect(GemmaEmbedder.cosine(portuguese, documents[0]) > GemmaEmbedder.cosine(portuguese, documents[1]))
        let portugueseNotes = try await embedder.embed(documents: [
            (title: "Viagem a Lisboa", text: "O voo de regresso é a 14 de março, às 12h."),
            (title: "Receitas", text: "Molho de tomate com manjericão e alho, cozinhe vinte minutos."),
        ])
        #expect(GemmaEmbedder.cosine(query, portugueseNotes[0]) > GemmaEmbedder.cosine(query, portugueseNotes[1]))
        // A long text uses a longer sequence length and still gives a unit vector.
        let long = try await embedder.vector(for: String(repeating: "The return flight is on 14 March. ", count: 60))
        #expect(abs(GemmaEmbedder.cosine(long, long) - 1) < 0.001 && long.count == 768)
    }

    @Test("a folder whose contents don't match its manifest is rejected", .enabled(if: hasModel))
    func hashMismatchRejected() throws {
        let copy = FileManager.default.temporaryDirectory.appending(path: "model-copy-\(UUID().uuidString)")
        let package = copy.appending(path: "EmbeddingGemma2.mlpackage")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        for name in ["manifest.json", "prompts.json", "probe.json", "vocab.tsv", "merges.tsv"] {
            try FileManager.default.copyItem(at: modelDirectory.appending(path: name), to: copy.appending(path: name))
        }
        try Data("not the model".utf8).write(to: package.appending(path: "weights.bin"))
        #expect(throws: SearchModelFiles.Failure.hashMismatch) { _ = try SearchModelFiles(directory: copy) }
        #expect(throws: SearchModelFiles.Failure.hashMismatch) {
            _ = try SearchModelFiles(directory: modelDirectory, expectedSHA256: String(repeating: "0", count: 64))
        }
        _ = try SearchModelFiles(directory: modelDirectory)
    }

    @Test(
        "load time on the GPU alone, for comparison (set IBUDDY_BENCHMARK=1)",
        .enabled(if: hasModel && ProcessInfo.processInfo.environment["IBUDDY_BENCHMARK"] != nil))
    func gpuLoadTime() async throws {
        let files = try SearchModelFiles(directory: modelDirectory)
        let compiled = FileManager.default.temporaryDirectory.appending(path: "compiled-gpu-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: compiled) }
        _ = try await GemmaEmbedder.load(files: files, compiledDirectory: compiled, computeUnits: [.cpuAndGPU])
        let started = ContinuousClock.now
        _ = try await GemmaEmbedder.load(files: files, compiledDirectory: compiled, computeUnits: [.cpuAndGPU])
        timings.info("cpuAndGPU load of a compiled model: \((ContinuousClock.now - started).description)")
    }
}
