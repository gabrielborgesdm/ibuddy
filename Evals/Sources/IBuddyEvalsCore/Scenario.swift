public import Foundation
public import IBuddyCore

/// What a scenario expects of a turn.
public struct Expectations: Sendable, Hashable {
    /// The tools the model must call, in order. `nil` doesn't check.
    public var tools: [String]?
    /// How many confirmations the user must be asked for. `nil` doesn't check.
    public var confirmations: Int?
    /// Text the answer must contain, ignoring case.
    public var answerContains: [String] = []
    /// Text the answer must not contain, ignoring case.
    public var answerExcludes: [String] = []

    public init(
        tools: [String]? = nil, confirmations: Int? = nil, answerContains: [String] = [],
        answerExcludes: [String] = []
    ) {
        self.tools = tools
        self.confirmations = confirmations
        self.answerContains = answerContains
        self.answerExcludes = answerExcludes
    }
}

/// One thing a user might say, and what should happen.
public struct Scenario: Sendable, Hashable {
    public let name: String
    public let summary: String
    public let prompt: String
    /// What was said before the prompt, oldest first.
    public let history: [ChatMessage]
    public let expectations: Expectations

    public init(
        name: String, summary: String = "", prompt: String, history: [ChatMessage] = [],
        expectations: Expectations = Expectations()
    ) {
        self.name = name
        self.summary = summary
        self.prompt = prompt
        self.history = history
        self.expectations = expectations
    }

    /// Reads a scenario from the text of a scenario file.
    ///
    /// - Throws: ``ScenarioError`` if the file is malformed or has no prompt.
    public init(yaml text: String, file: String) throws {
        let root = try MiniYAML.parse(text, file: file)
        guard case .scalar(let prompt)? = root["prompt"], !prompt.isEmpty else {
            throw ScenarioError(file: file, message: "a scenario needs a `prompt`")
        }
        var expectations = Expectations()
        if case .map(let expect)? = root["expect"] {
            if case .list(let tools)? = expect["tools"] { expectations.tools = tools }
            if case .scalar(let count)? = expect["confirmations"] {
                guard let number = Int(count) else {
                    throw ScenarioError(file: file, message: "`confirmations` must be a number")
                }
                expectations.confirmations = number
            }
            if case .list(let items)? = expect["answer_contains"] { expectations.answerContains = items }
            if case .list(let items)? = expect["answer_excludes"] { expectations.answerExcludes = items }
        }
        let fallback = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
        let name: String
        if case .scalar(let given)? = root["name"] { name = given } else { name = fallback }
        let summary: String
        if case .scalar(let given)? = root["description"] { summary = given } else { summary = "" }
        var history: [ChatMessage] = []
        if case .list(let lines)? = root["history"] {
            history = try lines.map { try Self.message(from: $0, file: file) }
        }
        self.init(name: name, summary: summary, prompt: prompt, history: history, expectations: expectations)
    }

    /// A history line such as `user: Hi` or `assistant: Hello!`.
    private static func message(from line: String, file: String) throws -> ChatMessage {
        if line.hasPrefix("user:") {
            return .user(line.dropFirst("user:".count).trimmingCharacters(in: .whitespaces))
        }
        if line.hasPrefix("assistant:") {
            return .assistant(line.dropFirst("assistant:".count).trimmingCharacters(in: .whitespaces))
        }
        throw ScenarioError(file: file, message: "a history line starts with `user:` or `assistant:`: \(line)")
    }

    /// Every `*.yaml` scenario in `directory`, sorted by file name.
    ///
    /// - Throws: ``ScenarioError`` for the first file that can't be read.
    public static func load(from directory: URL) throws -> [Self] {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "yaml" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return try files.map { file in
            try Self(yaml: String(contentsOf: file, encoding: .utf8), file: file.lastPathComponent)
        }
    }
}
