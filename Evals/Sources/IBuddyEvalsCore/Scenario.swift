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
    /// Whether the model must search the web (`true`) or must not (`false`). `nil` doesn't check.
    public var searches: Bool?  // swiftlint:disable:this discouraged_optional_boolean
    /// The fewest web pages the answer must cite. `nil` doesn't check.
    public var minimumSources: Int?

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
        if case .map(let expect)? = root["expect"] { expectations = try Self.expectations(from: expect, file: file) }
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

    /// The `expect` section of a scenario file.
    private static func expectations(from expect: [String: YAMLValue], file: String) throws -> Expectations {
        var expectations = Expectations()
        if case .list(let tools)? = expect["tools"] { expectations.tools = tools }
        expectations.confirmations = try number(expect["confirmations"], named: "confirmations", file: file)
        if case .list(let items)? = expect["answer_contains"] { expectations.answerContains = items }
        if case .list(let items)? = expect["answer_excludes"] { expectations.answerExcludes = items }
        if case .scalar(let value)? = expect["searches"] {
            guard let searches = Bool(value) else {
                throw ScenarioError(file: file, message: "`searches` must be true or false")
            }
            expectations.searches = searches
        }
        expectations.minimumSources = try number(expect["sources_at_least"], named: "sources_at_least", file: file)
        return expectations
    }

    /// A whole number from the scenario file, or `nil` when the key is absent.
    private static func number(_ value: YAMLValue?, named key: String, file: String) throws -> Int? {
        guard case .scalar(let text)? = value else { return nil }
        guard let number = Int(text) else { throw ScenarioError(file: file, message: "`\(key)` must be a number") }
        return number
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
