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

    /// How often the model opened the right plugins, over the scenarios that grade it, and how often it replied
    /// without one.
    var choosingSummary: String? {
        let recorded = outcomes.compactMap(\.choices)
        guard !recorded.isEmpty else { return nil }
        let graded = outcomes.compactMap(\.openedRight)
        var parts = ["\(graded.filter { $0 }.count) of \(graded.count) right"]
        parts.append("replied without a plugin \(recorded.filter(\.replied).count) time(s)")
        return parts.joined(separator: "; ")
    }

    /// The seconds a scenario took: the average and the slowest, over those that ran.
    var timeSummary: String? {
        let times = outcomes.filter { $0.error == nil }.map(\.seconds)
        guard let slowest = times.max() else { return nil }
        let average = times.reduce(0, +) / Double(times.count)
        return "\(String(format: "%.1f", average)) s on average, \(String(format: "%.1f", slowest)) s at most"
    }

    /// The report text.
    public var markdown: String {
        var lines = [
            "# Eval run",
            "",
            "- Provider: \(provider)",
            "- Date: \(date.formatted(.iso8601))",
            "- Result: \(passedCount) of \(outcomes.count) scenarios passed",
        ]
        if let choosing = choosingSummary { lines.append("- Opening plugins: \(choosing)") }
        if let time = timeSummary { lines.append("- Time per scenario: \(time)") }
        lines.append("")
        for outcome in outcomes {
            lines.append("## \(outcome.passed ? "✅" : "❌") \(outcome.scenario.name)")
            lines.append("")
            lines.append("> \(outcome.scenario.prompt)")
            lines.append("")
            lines.append(
                "- Tools called: \(outcome.toolsCalled.isEmpty ? "none" : outcome.toolsCalled.joined(separator: ", "))")
            lines.append("- Confirmations: \(outcome.confirmations)")
            if let choices = outcome.choices {
                let verdict = outcome.openedRight.map { $0 ? " (right)" : " (wrong)" } ?? ""
                let opened = choices.opened.isEmpty ? "none" : choices.opened.joined(separator: ", ")
                lines.append(
                    "- Plugins opened: \(opened)\(choices.replied ? "; replied without a plugin" : "")\(verdict)")
            }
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
