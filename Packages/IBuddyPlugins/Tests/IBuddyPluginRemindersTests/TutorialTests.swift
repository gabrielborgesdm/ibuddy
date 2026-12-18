import Foundation
import Testing

/// The "Build your first plugin" tutorial shows code from the Reminders plugin.
///
/// Each block names its file on its first line. Every other line must appear in that file, in the same order,
/// so the tutorial can't show code that no longer exists. A line that is only `// …` skips code between two
/// lines.
@Suite("Plugin tutorial")
struct TutorialTests {
    private static var root: URL {
        var url = URL(fileURLWithPath: #filePath)
        while url.path != "/", !FileManager.default.fileExists(atPath: url.appending(path: "AGENTS.md").path) {
            url.deleteLastPathComponent()
        }
        return url
    }

    private struct Block {
        let file: String
        let lines: [String]
    }

    private func blocks() throws -> [Block] {
        let article = Self.root.appending(
            path: "Packages/IBuddyKit/Sources/IBuddyPluginSDK/IBuddyPluginSDK.docc/BuildYourFirstPlugin.md")
        let text = try String(contentsOf: article, encoding: .utf8)
        var result: [Block] = []
        var current: [String]?
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("```swift") {
                current = []
            } else if line.hasPrefix("```"), let lines = current {
                if let first = lines.first, first.hasPrefix("// File: ") {
                    result.append(
                        Block(file: String(first.dropFirst("// File: ".count)), lines: Array(lines.dropFirst())))
                }
                current = nil
            } else if current != nil {
                current?.append(line)
            }
        }
        return result
    }

    @Test("the tutorial has a block for each step")
    func hasBlocks() throws {
        #expect(try blocks().count >= 6)
    }

    @Test("every line of code in the tutorial is in the plugin it comes from, in order")
    func codeMatchesThePlugin() throws {
        for block in try blocks() {
            let source = try String(contentsOf: Self.root.appending(path: block.file), encoding: .utf8)
                .components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
            var position = 0
            for line in block.lines.map({ $0.trimmingCharacters(in: .whitespaces) }) where !line.isEmpty {
                if line == "// …" { continue }
                guard let found = source[position...].firstIndex(of: line) else {
                    Issue.record("“\(line)” isn't in \(block.file) after the line before it")
                    break
                }
                position = found + 1
            }
        }
    }
}
