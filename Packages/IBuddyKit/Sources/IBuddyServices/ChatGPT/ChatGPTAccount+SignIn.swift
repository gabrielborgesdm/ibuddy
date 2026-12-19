internal import CryptoKit
public import Foundation
internal import IBuddyCore
internal import Security

extension ChatGPTAccount {
    /// Starts a sign-in: checks OpenAI's configuration, starts the receiver and builds the address to open.
    ///
    /// Only one attempt exists at a time, and a new one ends the old one.
    public func beginSignIn() async throws -> SignInAttempt {
        await prepare()
        await cancelSignIn()
        let discovery = try await self.discovery()

        let hostID = try await deviceID()
        let storedClient = (try? await secrets.secret(forKey: Item.clientID)).flatMap { $0 }
        let usedStored = storedClient != nil
        let clientID = storedClient ?? ChatGPTConfiguration.dynamicClientID
        let state = Self.randomToken(24)
        let nonce = Self.randomToken(24)
        let verifier = Self.randomToken(64)

        let receiver = makeReceiver()
        let redirect: URL
        do {
            redirect = try await receiver.start(state: state)
        } catch {
            logSink.log(.error, "ChatGPT: the sign-in receiver couldn't start")
            throw ChatGPTSignInError.failed
        }

        var items: [URLQueryItem] = [
            .init(name: "client_id", value: clientID), .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: redirect.absoluteString),
            .init(name: "scope", value: ChatGPTConfiguration.scopes),
            .init(name: "resource", value: configuration.resource), .init(name: "state", value: state),
            .init(name: "nonce", value: nonce),
            .init(name: "code_challenge", value: Self.challenge(for: verifier)),
            .init(name: "code_challenge_method", value: "S256"), .init(name: "ext_agent_host_id", value: hostID),
        ]
        if !usedStored { items.append(.init(name: "agent_name_hint", value: configuration.agentName)) }
        guard var components = URLComponents(url: discovery.authorization, resolvingAgainstBaseURL: false) else {
            await receiver.stop()
            throw ChatGPTSignInError.failed
        }
        components.queryItems = items
        guard let url = components.url else {
            await receiver.stop()
            throw ChatGPTSignInError.failed
        }
        // Another sign-in may have started while this one awaited: only the newest keeps a receiver.
        let previous = attempt
        attempt = Attempt(
            state: state, nonce: nonce, verifier: verifier, redirect: redirect, clientID: clientID,
            usedStoredClient: usedStored, discovery: discovery, receiver: receiver)
        await previous?.receiver.stop()
        return SignInAttempt(authorizeURL: url, waitForCallback: { await receiver.waitForCallback() })
    }

    /// Ends a sign-in in progress, for example because the user closed the sheet.
    ///
    /// Nothing is stored.
    public func cancelSignIn() async {
        guard let current = attempt else { return }
        attempt = nil
        await current.receiver.stop()
    }

    /// Finishes the sign-in with the address OpenAI redirected to.
    ///
    /// The response is accepted only if its `state` is the attempt's, its issuer is OpenAI's, and the ID token's
    /// signature, issuer, audience, expiry and nonce check out. Anything else stores nothing.
    public func completeSignIn(callback: URL) async throws {
        await prepare()
        guard let current = attempt else { throw ChatGPTSignInError.noSignInInProgress }
        attempt = nil
        await current.receiver.stop()

        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard let state = value("state"), JWTVerifier.constantTimeEqual(state, current.state) else {
            logSink.log(.error, "ChatGPT: a sign-in callback with the wrong state was rejected")
            throw ChatGPTSignInError.rejected
        }
        guard let issuer = value("iss"), issuer == current.discovery.issuer else {
            logSink.log(.error, "ChatGPT: a sign-in callback from another issuer was rejected")
            throw ChatGPTSignInError.rejected
        }
        if let error = value("error") {
            logSink.log(.info, "ChatGPT: sign-in ended on OpenAI's page with '\(error)'")
            throw error == "access_denied" ? ChatGPTSignInError.declined : ChatGPTSignInError.failed
        }
        guard let code = value("code") else { throw ChatGPTSignInError.rejected }
        let clientID = value("client_id") ?? current.clientID

        let response = try await exchange(code: code, clientID: clientID, attempt: current)
        let claims = try await verifiedClaims(of: response, clientID: clientID, attempt: current)
        guard (response.scope ?? "").split(separator: " ").contains(Substring(ChatGPTConfiguration.planScope)) else {
            logSink.log(.info, "ChatGPT: sign-in finished without permission to use the plan")
            throw ChatGPTSignInError.planUsageNotGranted
        }

        let previous = (try? await secrets.secret(forKey: Item.account)).flatMap { $0 }
        if let previous, previous != claims.subject {
            preferences.chatGPTModel = nil
            preferences.chatGPTWelcomeShown = false
            listing.withLock { $0.searchRefused = [] }
        }
        try await store(response, claims: claims, clientID: clientID)
        preferences.chatGPTEndReason = nil
        logSink.log(.info, "ChatGPT: signed in")
        await refreshModels()
        await publish()
    }

    /// Stores a new session.
    ///
    /// Each write gives up the actor, so a sign-out that ran between them deletes what was written, and the
    /// sign-in fails.
    private func store(_ response: TokenResponse, claims: IDTokenClaims, clientID: String) async throws {
        generation += 1
        let started = generation
        do {
            try await secrets.setSecret(clientID, forKey: Item.clientID)
            try await secrets.setSecret(claims.subject, forKey: Item.account)
            try await secrets.setSecret(claims.email, forKey: Item.email)
            try await secrets.setSecret(response.idToken, forKey: Item.idToken)
            try await secrets.setSecret(response.refreshToken, forKey: Item.refreshToken)
            try await writeAccessToken(response)
        } catch {
            await deleteTokens()
            throw ChatGPTSignInError.failed
        }
        guard generation == started else {
            await deleteTokens()
            throw ChatGPTSignInError.failed
        }
    }

    /// The device's id for OpenAI, made once and never changed.
    func deviceID() async throws -> String {
        if let existing = (try? await secrets.secret(forKey: Item.hostID)).flatMap({ $0 }) { return existing }
        let created = "urn:uuid:\(UUID().uuidString.lowercased())"
        do {
            try await secrets.setSecret(created, forKey: Item.hostID)
        } catch {
            throw ChatGPTSignInError.failed
        }
        return created
    }

    private func exchange(code: String, clientID: String, attempt: Attempt) async throws -> TokenResponse {
        let status: Int
        let body: Data
        do {
            (status, body) = try await postForm(
                attempt.discovery.token,
                [
                    "grant_type": "authorization_code", "code": code, "redirect_uri": attempt.redirect.absoluteString,
                    "client_id": clientID, "code_verifier": attempt.verifier, "resource": configuration.resource,
                ])
        } catch {
            throw error is URLError ? ChatGPTSignInError.offline : ChatGPTSignInError.failed
        }
        guard status == 200, let response = try? JSONDecoder().decode(TokenResponse.self, from: body) else {
            let code = Self.errorCode(in: body) ?? "none"
            logSink.log(.error, "ChatGPT: the code exchange failed with status \(status) (\(code))")
            if attempt.usedStoredClient, ["invalid_client", "unauthorized_client", "invalid_grant"].contains(code) {
                // The registration was made for another account, or OpenAI dropped it. Register again next time.
                try? await secrets.setSecret(nil, forKey: Item.clientID)
                throw ChatGPTSignInError.registrationRefused
            }
            throw ChatGPTSignInError.failed
        }
        return response
    }

    private func verifiedClaims(
        of response: TokenResponse, clientID: String, attempt: Attempt
    ) async throws -> IDTokenClaims {
        guard let idToken = response.idToken else { throw ChatGPTSignInError.rejected }
        let expectations = JWTVerifier.Expectations(
            issuer: attempt.discovery.issuer, audience: clientID, nonce: attempt.nonce, now: now())
        var refetched = false
        while true {
            let keys = try await signingKeys(from: attempt.discovery.jwks, forceRefresh: refetched)
            do {
                return try JWTVerifier().verify(idToken, keys: keys, expectations: expectations)
            } catch JWTError.unknownKey where !refetched {
                refetched = true
            } catch {
                logSink.log(.error, "ChatGPT: the ID token was rejected")
                throw ChatGPTSignInError.rejected
            }
        }
    }

    private func signingKeys(from url: URL, forceRefresh: Bool) async throws -> [JSONWebKey] {
        if !keyCache.isEmpty, !forceRefresh { return keyCache }
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await http.send(URLRequest(url: url))
        } catch {
            throw error is URLError ? ChatGPTSignInError.offline : ChatGPTSignInError.failed
        }
        struct KeySet: Decodable { let keys: [JSONWebKey] }
        guard response.statusCode == 200, let set = try? JSONDecoder().decode(KeySet.self, from: data) else {
            throw ChatGPTSignInError.failed
        }
        keyCache = set.keys
        return set.keys
    }

    static func randomToken(_ byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        precondition(status == errSecSuccess, "The system couldn't make random bytes")
        return Data(bytes).base64URLEncoded
    }

    static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncoded
    }
}
