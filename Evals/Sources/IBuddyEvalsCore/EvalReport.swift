public import Foundation

/// The results of one run, as a Markdown report.
public struct EvalReport: Sendable {
    public let provider: String
    public let date: Date
    public let outcomes: [EvalOutcome]

    public init(provider: String, date: Date, outcomes: [EvalOutcome]) {
        self.provider = provider
        self.date = date
        self.outcomes = outcomes
    }

    /// How many scenarios passed.
    public var passedCount: Int { outcomes.filter(\.passed).count }

    /// The report text.
    public var markdown: String {
        var lines = [
            "# Eval run",
            "",
            "- Provider: \(provider)",
            "- Date: \(date.formatted(.iso8601))",
            "- Result: \(passedCount) of \(outcomes.count) scenarios passed",
            "",
        ]
        for outcome in outcomes {
            lines.append("## \(outcome.passed ? "✅" : "❌") \(outcome.scenario.name)")
            lines.append("")
            lines.append("> \(outcome.scenario.prompt)")
            lines.append("")
            lines.append(
                "- Tools called: \(outcome.toolsCalled.isEmpty ? "none" : outcome.toolsCalled.joined(separator: ", "))")
            lines.append("- Confirmations: \(outcome.confirmations)")
            if outcome.searched || !outcome.sources.isEmpty {
                lines.append("- Searched the web: \(outcome.searched ? "yes" : "no")")
                for source in outcome.sources { lines.append("- Source: <\(source)>") }
            }
            lines.append("- Time: \(String(format: "%.1f", outcome.seconds)) s")
            if let error = outcome.error { lines.append("- Could not run: \(error)") }
            for failure in outcome.failures { lines.append("- Failed: \(failure)") }
            lines.append("")
            lines.append("Answer:")
            lines.append("")
            lines.append(outcome.answer.isEmpty ? "_(none)_" : outcome.answer)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// Writes the report into `directory` and returns its file.
    ///
    /// - Throws: Whatever the file system throws.
    public func write(to directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: "")
        let file = directory.appending(path: "\(stamp)-\(provider).md")
        try markdown.write(to: file, atomically: true, encoding: .utf8)
        return file
    }
}
