internal import Foundation
public import IBuddyCore

/// Fits a request into a model's context window.
///
/// Token counts are estimates, so a margin of the window is always kept free for the model's answer. The
/// request is counted as a whole: the system message, the offered tool definitions, the history and the
/// current turn.
public struct ContextBudget: Sendable {
    /// The share of the window kept free for the model's answer.
    public static let defaultMargin = 0.10
    /// The margin used for the one retry after a provider says the request was still too long.
    public static let retryMargin = 0.30

    /// A request that fits.
    public struct Fitted: Sendable {
        /// The messages to send, system message first.
        public var messages: [ChatMessage]
        /// How many older messages were left out.
        public var droppedMessages: Int
        /// How many tool results were shortened.
        public var truncatedResults: Int
    }

    private let estimator: any TokenEstimator

    /// Tokens charged for each message on top of its text, for role markers and framing.
    private static let messageOverhead = 4
    /// The least a truncated tool result keeps, in tokens.
    private static let smallestResult = 16

    /// Creates a budget that counts tokens with `estimator`.
    public init(estimator: any TokenEstimator = ConservativeTokenEstimator()) {
        self.estimator = estimator
    }

    /// Fits `messages` and `tools` into `window` tokens, keeping `margin` of it free.
    ///
    /// Older history is dropped first, oldest first, in whole units so a tool result never loses the
    /// assistant message that asked for it. The system message, the offered tools and the current turn
    /// (the last user message and everything after it) are kept. If the current turn alone is too big, its
    /// largest tool results are truncated with a notice.
    ///
    /// - Parameters:
    ///   - system: The system message.
    ///   - messages: The history followed by the current turn.
    ///   - tools: The tool definitions that will be offered. They count toward the budget.
    ///   - window: The provider's context window in tokens. Zero or less means no limit.
    ///   - margin: The share of the window to keep free for the answer.
    /// - Returns: The messages to send, with what was dropped and shortened to make them fit.
    /// - Throws: ``ProviderError/contextTooLong`` if what must be kept doesn't fit.
    public func fit(
        system: String, messages: [ChatMessage], tools: [ToolDefinition], window: Int, margin: Double
    ) throws -> Fitted {
        let systemMessage = ChatMessage.system(system)
        guard window > 0 else {
            return Fitted(messages: [systemMessage] + messages, droppedMessages: 0, truncatedResults: 0)
        }
        let budget = Int(Double(window) * (1 - margin))

        let currentStart = messages.lastIndex { $0.role == .user } ?? 0
        let past = Array(messages[..<currentStart])
        var current = Array(messages[currentStart...])
        let fixed = tokens(of: [systemMessage]) + tokens(of: tools)

        var truncated = 0
        var protected = fixed + tokens(of: current)
        if protected > budget {
            truncated = shorten(&current, bySavingAtLeast: protected - budget, toolTokens: tokens(of: tools))
            protected = fixed + tokens(of: current)
            guard protected <= budget else { throw ProviderError.contextTooLong }
        }

        let kept = newestUnits(of: past, fittingIn: budget - protected)
        return Fitted(
            messages: [systemMessage] + kept + current, droppedMessages: past.count - kept.count,
            truncatedResults: truncated)
    }

    // MARK: Counting

    /// The estimated tokens of `messages`.
    func tokens(of messages: [ChatMessage]) -> Int {
        messages.reduce(0) { total, message in
            let calls = message.toolCalls.reduce(0) { sum, call in
                sum + estimator.estimateTokens(in: call.name) + estimator.estimateTokens(in: Self.json(call.arguments))
            }
            return total + Self.messageOverhead + estimator.estimateTokens(in: message.content) + calls
        }
    }

    private func tokens(of tools: [ToolDefinition]) -> Int {
        tools.reduce(0) { $0 + Self.messageOverhead + estimator.estimateTokens(in: Self.json($1)) }
    }

    private static func json(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
    }

    // MARK: History

    /// The newest whole units of `past` that fit in `room` tokens, starting at a user message.
    private func newestUnits(of past: [ChatMessage], fittingIn room: Int) -> [ChatMessage] {
        var kept: [[ChatMessage]] = []
        var used = 0
        for unit in units(of: past).reversed() {
            let cost = tokens(of: unit)
            guard used + cost <= room else { break }
            kept.insert(unit, at: 0)
            used += cost
        }
        // A conversation sent to a model starts with the user.
        while let first = kept.first, first.first?.role != .user { kept.removeFirst() }
        return kept.flatMap { $0 }
    }

    /// Groups messages so that an assistant message and the tool results that answer it stay together.
    private func units(of messages: [ChatMessage]) -> [[ChatMessage]] {
        var units: [[ChatMessage]] = []
        var index = 0
        while index < messages.count {
            var unit = [messages[index]]
            index += 1
            if unit[0].role == .assistant, !unit[0].toolCalls.isEmpty {
                while index < messages.count, messages[index].role == .tool {
                    unit.append(messages[index])
                    index += 1
                }
            }
            units.append(unit)
        }
        return units
    }

    // MARK: Truncation

    /// Shortens the largest tool results until at least `saving` tokens are saved.
    ///
    /// Returns how many it shortened.
    private func shorten(_ messages: inout [ChatMessage], bySavingAtLeast saving: Int, toolTokens _: Int) -> Int {
        var remaining = saving
        var shortened = 0
        let largestFirst = messages.indices
            .filter { messages[$0].role == .tool }
            .sorted { messages[$0].content.count > messages[$1].content.count }
        for index in largestFirst where remaining > 0 {
            let before = tokens(of: [messages[index]])
            guard let replacement = truncated(messages[index], toSave: remaining) else { continue }
            messages[index] = replacement
            remaining -= before - tokens(of: [replacement])
            shortened += 1
        }
        return shortened
    }

    /// `message` with its tool result cut so that about `saving` tokens are saved, and a notice appended.
    private func truncated(_ message: ChatMessage, toSave saving: Int) -> ChatMessage? {
        let original = message.content
        let total = estimator.estimateTokens(in: original)
        guard total > Self.smallestResult else { return nil }
        // Leave room for the notice itself.
        let noticeReserve = estimator.estimateTokens(in: Self.notice(omitted: original.count))
        var target = max(total - saving - noticeReserve, Self.smallestResult)
        for _ in 0..<6 {
            let keep = max(0, Int(Double(original.count) * Double(target) / Double(max(total, 1))))
            let content = String(original.prefix(keep)) + Self.notice(omitted: original.count - keep)
            var result = message
            result.content = content
            if let payload = message.toolResult {
                result.toolResult = ToolResultPayload(
                    callID: payload.callID, name: payload.name, content: content, isError: payload.isError)
            }
            let saved = tokens(of: [message]) - tokens(of: [result])
            if saved >= saving || target <= Self.smallestResult { return result }
            target = max(target - (saving - saved), Self.smallestResult)
        }
        return nil
    }

    private static func notice(omitted: Int) -> String {
        "\n[truncated: \(omitted) characters omitted]"
    }
}
