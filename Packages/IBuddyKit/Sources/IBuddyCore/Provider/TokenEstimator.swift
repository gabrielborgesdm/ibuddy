/// Estimates how many tokens some text takes in a model's context window.
///
/// Counts are estimates, so callers keep a safety margin. The protocol lets a provider supply an exact
/// tokenizer later.
public protocol TokenEstimator: Sendable {
    /// The estimated token count of `text`.
    func estimateTokens(in text: String) -> Int
}

/// Counts one token per three UTF-8 bytes, rounded up.
///
/// Deliberately pessimistic.
public struct ConservativeTokenEstimator: TokenEstimator {
    /// Creates the estimator.
    public init() {}

    public func estimateTokens(in text: String) -> Int {
        (text.utf8.count + 2) / 3
    }
}
