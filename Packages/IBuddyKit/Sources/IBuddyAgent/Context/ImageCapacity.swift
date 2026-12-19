internal import Foundation
internal import IBuddyCore

/// How many images a message can have for a model to take them within its context window.
enum ImageCapacity {
    /// What typed text is assumed to take, so the number doesn't change while the user types.
    static let typedTextAllowance = 500
    /// What is kept free for the model's answer.
    static let answerReserve = 1_000

    /// The most images that fit.
    ///
    /// - Parameters:
    ///   - window: The model's context window.
    ///   - fixed: The tokens of the system message and the offered tools.
    ///   - typedText: The tokens of the typed text. The allowance is used when it is smaller.
    ///   - tokensPerImage: What one image costs.
    /// - Returns: How many images fit.
    static func maxImages(window: Int, fixed: Int, typedText: Int = 0, tokensPerImage: Int) -> Int {
        guard window > 0 else { return Int.max }
        let room = window - fixed - max(typedText, typedTextAllowance) - answerReserve
        return max(0, room / max(tokensPerImage, 1))
    }

    /// The tokens of the system message and tools when the router offers the largest tools there are, so the
    /// result holds whatever the user types.
    static func worstCaseFixedTokens(
        system: String, tools: [ToolDefinition], maxTools: Int, estimator: any TokenEstimator
    ) -> Int {
        let overhead = 4
        let sizes = tools.map { overhead + estimator.estimateTokens(in: json($0)) }.sorted(by: >)
        return overhead + estimator.estimateTokens(in: system) + sizes.prefix(max(maxTools, 0)).reduce(0, +)
    }

    static func json(_ value: some Encodable) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).flatMap { String(bytes: $0, encoding: .utf8) } ?? ""
    }
}
