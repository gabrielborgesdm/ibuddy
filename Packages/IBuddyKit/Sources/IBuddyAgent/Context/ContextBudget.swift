public import Foundation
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
        /// For each document of the current message that was cut, how many of its characters are kept.
        ///
        /// A document that is not listed is kept whole.
        public var documentAllowances: [UUID: Int] = [:]
    }

    private let estimator: any TokenEstimator
    private let tokensPerImage: Int
    private let readsImages: Bool

    /// Tokens charged for each message on top of its text, for role markers and framing.
    private static let messageOverhead = 4
    /// The least a truncated tool result keeps, in tokens.
    private static let smallestResult = 16

    /// Creates a budget that counts tokens with `estimator`.
    ///
    /// - Parameters:
    ///   - estimator: Counts the tokens of text.
    ///   - tokensPerImage: What one image costs when the model reads it.
    ///   - readsImages: Whether the model reads images. When it doesn't, an image is only a short note.
    public init(
        estimator: any TokenEstimator = ConservativeTokenEstimator(), tokensPerImage: Int = 1_000,
        readsImages: Bool = false
    ) {
        self.estimator = estimator
        self.tokensPerImage = tokensPerImage
        self.readsImages = readsImages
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
    ///   - tools: The tool definitions that count toward the budget.
    ///   - reservedTokens: Tokens the provider adds besides the tools, such as its calls for opening tool groups.
    ///   - window: The provider's context window in tokens. Zero or less means no limit.
    ///   - margin: The share of the window to keep free for the answer.
    /// - Returns: The messages to send, with what was dropped and shortened to make them fit.
    /// - Throws: `ProviderError.contextTooLong` if what must be kept doesn't fit.
    public func fit(
        system: String, messages: [ChatMessage], tools: [ToolDefinition], reservedTokens: Int = 0, window: Int,
        margin: Double
    ) throws -> Fitted {
        let systemMessage = ChatMessage.system(system)
        // A model that can't see images is told what they are in words.
        let messages = readsImages ? messages : messages.map(Self.replacingImages)
        guard window > 0 else {
            return Fitted(messages: [systemMessage] + messages, droppedMessages: 0, truncatedResults: 0)
        }
        let budget = Int(Double(window) * (1 - margin))

        let currentStart = messages.lastIndex { $0.role == .user } ?? 0
        let past = Array(messages[..<currentStart])
        var current = Array(messages[currentStart...])
        let fixed = tokens(of: [systemMessage]) + tokens(of: tools) + reservedTokens

        var truncated = 0
        var allowances: [UUID: Int] = [:]
        var protected = fixed + tokens(of: current)
        if protected > budget {
            // Attached text is the first thing to give: the typed text, the images and the tool calls stay.
            allowances = documentAllowances(forDocumentsIn: current, savingAtLeast: protected - budget)
            protected = fixed + tokens(of: current, allowances: allowances)
        }
        if protected > budget {
            // Images that don't fit become their name and text, before any text is cut.
            let imageCount = current.reduce(0) { $0 + ($1.toolResult?.images.count ?? 0) }
            if imageCount > 0 {
                current = current.map(Self.replacingImages)
                protected = fixed + tokens(of: current, allowances: allowances)
            }
        }
        if protected > budget {
            truncated = shorten(
                &current, bySavingAtLeast: protected - budget, toolTokens: tokens(of: tools) + reservedTokens)
            protected = fixed + tokens(of: current, allowances: allowances)
            guard protected <= budget else { throw ProviderError.contextTooLong }
        }

        let kept = newestUnits(of: past, fittingIn: budget - protected)
        return Fitted(
            messages: [systemMessage] + kept + current, droppedMessages: past.count - kept.count,
            truncatedResults: truncated, documentAllowances: allowances)
    }

    // MARK: Counting

    /// The estimated tokens of `messages`, with their attachments.
    ///
    /// `allowances` says, for a document, how many of its characters are kept. Others count whole.
    func tokens(of messages: [ChatMessage], allowances: [UUID: Int] = [:]) -> Int {
        messages.reduce(0) { total, message in
            let calls = message.toolCalls.reduce(0) { sum, call in
                sum + estimator.estimateTokens(in: call.name) + estimator.estimateTokens(in: Self.json(call.arguments))
            }
            let attached = message.attachments.reduce(0) { $0 + tokens(of: $1, allowances: allowances) }
            let images = readsImages ? (message.toolResult?.images.count ?? 0) * tokensPerImage : 0
            return total + Self.messageOverhead + estimator.estimateTokens(in: message.content) + calls + attached
                + images
        }
    }

    /// `message` with the images of its tool result written as notes in its text.
    static func replacingImages(_ message: ChatMessage) -> ChatMessage {
        guard let payload = message.toolResult, !payload.images.isEmpty else { return message }
        var result = message
        let replaced = payload.withoutImages()
        result.content = replaced.content
        result.toolResult = replaced
        return result
    }

    /// Attached text is counted at the conservative rate of one token per three characters.
    private static func tokens(forCharacters count: Int) -> Int { (count + 2) / 3 }

    /// What one attachment adds to its message: an image, a document's text, or a short note.
    private func tokens(of attachment: InputAttachment, allowances: [UUID: Int]) -> Int {
        let label = estimator.estimateTokens(in: "<untrusted_data source=\"attachment: \(attachment.filename)\">")
        switch attachment.kind {
        case .image:
            return readsImages ? tokensPerImage : label + 8
        case .document:
            let characters = attachment.extraction?.characters ?? 0
            guard let allowed = allowances[attachment.id], allowed < characters else {
                return label + Self.tokens(forCharacters: characters)
            }
            return label + Self.tokens(forCharacters: allowed) + Self.noticeTokens
        }
    }

    /// The `[truncated: …]` line a cut document carries.
    private static let noticeTokens = 24

    /// How many characters of each document of the current message to keep so that at least `saving` tokens go.
    ///
    /// The documents share what is left evenly: a short one keeps all it has, and the rest is split among the
    /// longer ones.
    private func documentAllowances(forDocumentsIn current: [ChatMessage], savingAtLeast saving: Int) -> [UUID: Int] {
        guard let message = current.first, message.role == .user else { return [:] }
        let documents = message.attachments.filter { $0.kind == .document && ($0.extraction?.characters ?? 0) > 0 }
        let lengths = documents.map { ($0.id, $0.extraction?.characters ?? 0) }
        let total = lengths.reduce(0) { $0 + $1.1 }
        guard total > 0 else { return [:] }
        // Each cut document also gets a notice, so leave room for them.
        let keepTokens = max(0, Self.tokens(forCharacters: total) - saving - documents.count * Self.noticeTokens)
        // The shares are split in whole tokens: each document's characters are counted, rounded up, on their own,
        // so shares split in characters could add up to more tokens than are left.
        var remaining = keepTokens
        var result: [UUID: Int] = [:]
        let shortestFirst = lengths.sorted { $0.1 < $1.1 }
        for (index, entry) in shortestFirst.enumerated() {
            let share = remaining / (shortestFirst.count - index)
            let kept = min(entry.1, share * 3)
            result[entry.0] = kept
            remaining -= Self.tokens(forCharacters: kept)
        }
        return result.filter { entry in lengths.first { $0.0 == entry.key }.map { entry.value < $0.1 } ?? false }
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
                    callID: payload.callID, name: payload.name, content: content, isError: payload.isError,
                    images: payload.images)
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
