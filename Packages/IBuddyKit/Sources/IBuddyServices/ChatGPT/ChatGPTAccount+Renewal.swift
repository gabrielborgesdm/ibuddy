internal import Foundation
internal import IBuddyCore

extension ChatGPTAccount {
    /// The renewal margin: a token that expires within this many seconds is renewed before use.
    static let renewalMargin: TimeInterval = 5 * 60

    public func accessToken() async throws -> String {
        await prepare()
        guard let session = await storedSession() else {
            throw ProviderError.unavailable(await missingSessionReason() ?? .signedOut)
        }
        guard let token = session.accessToken else { return try await renew() }
        let time = now()
        let remaining = session.accessExpiry.timeIntervalSince(time)
        if remaining > Self.renewalMargin { return token }
        // OpenAI asks apps not to renew before `earliest_refresh_at`. A token that is still good waits for it.
        if let earliest = session.earliestRefresh, time < earliest, remaining > 0 { return token }
        return try await renew()
    }

    public func renewAfterRejection(of token: String) async throws -> String {
        await prepare()
        guard let session = await storedSession() else {
            throw ProviderError.unavailable(await missingSessionReason() ?? .signedOut)
        }
        // Another turn already renewed it: use that token. This ignores `earliest_refresh_at`: a rejected token is no use.
        if let stored = session.accessToken, stored != token { return stored }
        return try await renew()
    }

    /// Renews the session, or joins the renewal already running.
    private func renew() async throws -> String {
        if let renewal {
            renewalJoins += 1
            return try await renewal.task.value
        }
        let id = UUID()
        let startedIn = generation
        let task = Task<String, any Error> { [self] in
            do {
                let token = try await performRenewal(generation: startedIn)
                finishRenewal(id)
                return token
            } catch {
                finishRenewal(id)
                throw error
            }
        }
        renewal = (id, task)
        return try await task.value
    }

    private func finishRenewal(_ id: UUID) {
        if renewal?.id == id { renewal = nil }
    }

    /// The refresh errors that mean the session is over, and the user has to sign in again.
    private static let terminalCodes: Set<String> = [
        "invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
        "refresh_token_invalidated", "refresh_token_reused",
    ]

    private func performRenewal(generation started: Int) async throws -> String {
        guard let session = await storedSession() else { throw ProviderError.unavailable(.signedOut) }
        let status: Int
        let body: Data
        do {
            let discovery = try await self.discovery()
            (status, body) = try await postForm(
                discovery.token,
                [
                    "grant_type": "refresh_token", "client_id": session.clientID,
                    "refresh_token": session.refreshToken, "resource": configuration.resource,
                ])
        } catch {
            if generation != started { throw ProviderError.unavailable(.signedOut) }
            throw Self.providerError(for: error)
        }
        // Signed out, or ended, while OpenAI was answering: store nothing, so the session can't come back.
        guard generation == started else { throw ProviderError.unavailable(.signedOut) }

        if (500..<600).contains(status) { throw ProviderError.unavailable(.serviceUnavailable) }
        guard status == 200, let response = try? JSONDecoder().decode(TokenResponse.self, from: body) else {
            let code = Self.errorCode(in: body) ?? "none"
            logSink.log(.error, "ChatGPT: renewal failed with status \(status) (\(code))")
            if Self.terminalCodes.contains(code) {
                await endSession(.signedOut)
                throw ProviderError.unavailable(.signedOut)
            }
            throw ProviderError.unknown
        }
        do {
            try await secrets.setSecret(response.refreshToken, forKey: Item.refreshToken)
            try await writeAccessToken(response)
        } catch {
            logSink.log(.error, "ChatGPT: the renewed session couldn't be stored")
            await endSession(.signedOut)
            throw ProviderError.unavailable(.signedOut)
        }
        // Each write above gives up the actor, so a sign-out may have run between them and been overwritten.
        guard generation == started else {
            await deleteTokens()
            throw ProviderError.unavailable(.signedOut)
        }
        logSink.log(.debug, "ChatGPT: session renewed")
        return response.accessToken
    }

    static func providerError(for error: any Error) -> ProviderError {
        if let provider = error as? ProviderError { return provider }
        if error is CancellationError { return .cancelled }
        if let url = error as? URLError { return url.code == .cancelled ? .cancelled : .network }
        if let signIn = error as? ChatGPTSignInError { return signIn == .offline ? .network : .unknown }
        return .unknown
    }
}
