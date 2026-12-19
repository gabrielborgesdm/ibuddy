internal import Foundation
internal import IBuddyCore

/// A failure OpenAI reported, as its status and error code.
struct ChatGPTAPIError: Error, Sendable, Hashable {
    /// The HTTP status, or `nil` when the failure arrived inside a stream that had already started.
    let status: Int?
    /// The `error.code` from the body.
    let code: String?
}

/// What the provider does about a failure.
enum ChatGPTFailureAction: Sendable, Hashable {
    /// The access token was rejected. Renew the session and send the request again once.
    case renewAndRetry
    /// End the session, recording `reason`, then fail with `error`.
    case endSession(UnavailableReason, then: ProviderError)
    /// The chosen model isn't offered. Tell the account to read the list again, then fail with `.modelNotOffered`.
    case modelRejected
    /// Fail with `error`.
    case fail(ProviderError)
}

/// Maps what OpenAI says went wrong to a typed provider error (the design's error table).
enum ChatGPTErrorMapping {
    static func action(for error: ChatGPTAPIError) -> ChatGPTFailureAction {
        if let known = action(forCode: error.code ?? "") { return known }
        switch error.status {
        case 401: return .renewAndRetry
        case 429: return .fail(.rateLimited)
        case .some(500), .some(502), .some(503), .some(504): return .fail(.unavailable(.serviceUnavailable))
        default: return .fail(.unknown)
        }
    }

    /// What an error code OpenAI documents means, or `nil` for a code that says nothing.
    private static func action(forCode code: String) -> ChatGPTFailureAction? {
        switch code {
        case "subscription_sharing_usage_limit_exceeded": .fail(.unavailable(.usageLimitReached))
        case "subscription_sharing_invalid_user", "token_revoked": .renewAndRetry
        case "subscription_sharing_user_not_eligible":
            .endSession(.planNotEligible, then: .unavailable(.planNotEligible))
        case "model_not_found": .modelRejected
        case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable":
            .fail(.unavailable(.serviceUnavailable))
        case "context_length_exceeded": .fail(.contextTooLong)
        case _ where code.hasPrefix("chatpass_v2_"): .endSession(.signedOut, then: .unavailable(.signedOut))
        default: nil
        }
    }

    /// The error from a failed HTTP response, given its status and body text.
    static func error(status: Int, body: String) -> ChatGPTAPIError {
        ChatGPTAPIError(status: status, code: code(inBody: body))
    }

    /// The `error.code` in an error body, or `nil`.
    static func code(inBody body: String) -> String? {
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: Data(body.utf8)) else { return nil }
        return code(in: value)
    }

    /// The error code in a JSON error, whichever shape OpenAI used: `error.code`, `response.error.code` or `code`.
    static func code(in value: JSONValue) -> String? {
        value["error"]?["code"]?.stringValue ?? value["response"]?["error"]?["code"]?.stringValue
            ?? value["code"]?.stringValue
    }

    /// The error a failure that isn't an OpenAI answer maps to.
    static func providerError(for error: any Error) -> ProviderError {
        if let provider = error as? ProviderError { return provider }
        if error is CancellationError { return .cancelled }
        if let url = error as? URLError { return url.code == .cancelled ? .cancelled : .network }
        return .unknown
    }
}
