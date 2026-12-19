public import Foundation

/// Recorded and hand-built ChatGPT responses, for tests that must not reach the network.
///
/// `milk-*`, `two-calls-*` and `unknown-model` were recorded from a real ChatGPT plan, with tokens, ids and
/// account-linked fields removed. The rest are built by hand from OpenAI's documented error codes.
public enum ChatGPTFixtures {
    /// A fixture couldn't be found.
    public struct Missing: Error, CustomStringConvertible {
        public let name: String
        public var description: String { "No ChatGPT fixture named \(name)" }
    }

    private static var folder: URL {
        Bundle.module.resourceURL?.appending(path: "Fixtures/chatgpt") ?? URL(fileURLWithPath: "/")
    }

    /// A file's text.
    public static func text(_ file: String) throws -> String {
        let url = folder.appending(path: file)
        guard let data = try? Data(contentsOf: url) else { throw Missing(name: file) }
        return (String(bytes: data, encoding: .utf8) ?? "")
    }

    /// A file's bytes.
    public static func data(_ file: String) throws -> Data {
        guard let data = try? Data(contentsOf: folder.appending(path: file)) else { throw Missing(name: file) }
        return data
    }

    /// A stream fixture, as the lines a streaming client would deliver.
    public static func lines(_ name: String) throws -> [String] {
        try text("\(name).sse").components(separatedBy: "\n")
    }

    /// An error fixture, as its status and body lines.
    ///
    /// The status is in the file name: `<name>.<status>.json`.
    public static func error(_ name: String) throws -> (status: Int, lines: [String]) {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let match = files.compactMap { file -> (String, Int)? in
            guard file.hasPrefix("\(name)."), file.hasSuffix(".json"),
                let status = Int(file.dropFirst(name.count + 1).dropLast(5))
            else { return nil }
            return (file, status)
        }.first
        guard let (file, status) = match else { throw Missing(name: name) }
        return (status, try text(file).components(separatedBy: "\n"))
    }
}
