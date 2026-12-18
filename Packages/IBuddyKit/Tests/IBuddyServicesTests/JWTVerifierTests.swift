import Foundation
import IBuddyTestSupport
import Testing

@testable import IBuddyServices

@Suite("ID token verification")
struct JWTVerifierTests {
    private let idp = FakeIdentityProvider()
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func keys(_ idp: FakeIdentityProvider? = nil) throws -> [JSONWebKey] {
        let source = idp ?? self.idp
        let data = try JSONSerialization.data(withJSONObject: ["keys": [source.jwk]])
        struct Set: Decodable { let keys: [JSONWebKey] }
        return try JSONDecoder().decode(Set.self, from: data).keys
    }

    private var expectations: JWTVerifier.Expectations {
        .init(issuer: idp.issuer, audience: "client-1", nonce: "nonce-1", now: now)
    }

    private func token(
        audience: [String] = ["client-1"], nonce: String? = "nonce-1", expiresIn: TimeInterval = 3600,
        issuer: String? = nil, kid: String? = nil, algorithm: String = "RS256", tamper: Bool = false,
        authorizedParty: String? = nil
    ) -> String {
        idp.idToken(
            audience: audience, nonce: nonce, expiresAt: now.addingTimeInterval(expiresIn), issuer: issuer, kid: kid,
            algorithm: algorithm, tamper: tamper, authorizedParty: authorizedParty)
    }

    @Test("a token whose authorized party is another client is refused")
    func otherAuthorizedPartyIsRefused() throws {
        #expect(throws: JWTError.wrongAudience) {
            try JWTVerifier().verify(
                token(audience: ["other", "client-1"], authorizedParty: "other"), keys: keys(),
                expectations: expectations)
        }
        let ours = try JWTVerifier().verify(
            token(audience: ["other", "client-1"], authorizedParty: "client-1"), keys: keys(),
            expectations: expectations)
        #expect(ours.subject == "user-1")
    }

    @Test("a good token gives its claims, and the audience may be a list")
    func goodToken() throws {
        let claims = try JWTVerifier().verify(
            token(audience: ["other", "client-1"]), keys: keys(), expectations: expectations)
        #expect(claims.subject == "user-1")
        #expect(claims.email == "ana@example.test")
    }

    @Test("a bad signature is refused")
    func badSignature() throws {
        #expect(throws: JWTError.badSignature) {
            try JWTVerifier().verify(token(tamper: true), keys: keys(), expectations: expectations)
        }
        #expect(throws: JWTError.badSignature, "A token signed by another key") {
            try JWTVerifier().verify(token(), keys: keys(FakeIdentityProvider()), expectations: expectations)
        }
    }

    @Test("an unknown kid is refused")
    func unknownKey() throws {
        #expect(throws: JWTError.unknownKey) {
            try JWTVerifier().verify(token(kid: "elsewhere"), keys: keys(), expectations: expectations)
        }
    }

    @Test("an algorithm other than RS256 is refused")
    func otherAlgorithm() throws {
        for algorithm in ["none", "HS256"] {
            #expect(throws: JWTError.unsupportedAlgorithm) {
                try JWTVerifier().verify(token(algorithm: algorithm), keys: keys(), expectations: expectations)
            }
        }
    }

    @Test("the wrong issuer, audience or nonce is refused")
    func wrongClaims() throws {
        #expect(throws: JWTError.wrongIssuer) {
            try JWTVerifier().verify(token(issuer: "https://evil.example"), keys: keys(), expectations: expectations)
        }
        #expect(throws: JWTError.wrongAudience) {
            try JWTVerifier().verify(token(audience: ["client-2"]), keys: keys(), expectations: expectations)
        }
        #expect(throws: JWTError.wrongNonce) {
            try JWTVerifier().verify(token(nonce: "other"), keys: keys(), expectations: expectations)
        }
        #expect(throws: JWTError.wrongNonce, "A token with no nonce at all") {
            try JWTVerifier().verify(token(nonce: nil), keys: keys(), expectations: expectations)
        }
    }

    @Test("an expired token is refused, with a minute of leeway")
    func expiry() throws {
        #expect(throws: JWTError.expired) {
            try JWTVerifier().verify(token(expiresIn: -120), keys: keys(), expectations: expectations)
        }
        #expect(throws: Never.self, "Thirty seconds past expiry is within the leeway") {
            try JWTVerifier().verify(token(expiresIn: -30), keys: keys(), expectations: expectations)
        }
    }

    @Test("text that isn't a token is refused")
    func malformed() throws {
        for text in ["", "a.b", "a.b.c", "not a token"] {
            #expect(throws: JWTError.malformed) {
                try JWTVerifier().verify(text, keys: keys(), expectations: expectations)
            }
        }
    }
}
