public import Foundation
internal import Security

/// Signs ID tokens with a key made for the test, and publishes the matching key set.
///
/// It lets sign-in tests use real RS256 verification with no network.
public final class FakeIdentityProvider: Sendable {
    // SAFETY: SecKey is an immutable, thread-safe CoreFoundation object.
    private nonisolated(unsafe) let privateKey: SecKey
    /// The `kid` the tokens name.
    public let keyID: String
    /// The issuer the tokens name.
    public let issuer: String

    /// Creates a provider with a new 2048-bit RSA key.
    public init(keyID: String = "test-key", issuer: String = "https://auth.example.test") {
        self.keyID = keyID
        self.issuer = issuer
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048]
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, nil) else {
            preconditionFailure("The test RSA key couldn't be created")
        }
        privateKey = key
    }

    /// The public key as a JWKS entry (a JSON object).
    public var jwk: [String: String] {
        guard let publicKey = SecKeyCopyPublicKey(privateKey),
            let der = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?
        else { return [:] }
        let (modulus, exponent) = Self.parsePKCS1(der)
        return [
            "kty": "RSA", "kid": keyID, "alg": "RS256", "use": "sig",
            "n": Self.base64URL(modulus), "e": Self.base64URL(exponent),
        ]
    }

    /// The JWKS document the provider publishes.
    public var jwksData: Data {
        (try? JSONSerialization.data(withJSONObject: ["keys": [jwk]])) ?? Data()
    }

    /// A signed ID token.
    ///
    /// Pass `kid` or `algorithm` to build a token the verifier must refuse, and `tamper` to break the signature.
    public func idToken(
        subject: String = "user-1", email: String? = "ana@example.test", audience: [String], nonce: String?,
        expiresAt: Date, issuer: String? = nil, kid: String? = nil, algorithm: String = "RS256", tamper: Bool = false,
        planType: String? = nil, authorizedParty: String? = nil
    ) -> String {
        var header: [String: Any] = ["alg": algorithm, "typ": "JWT", "kid": kid ?? keyID]
        if kid == "" { header["kid"] = nil }
        var claims: [String: Any] = [
            "iss": issuer ?? self.issuer, "sub": subject, "aud": audience.count == 1 ? audience[0] : audience,
            "exp": Int(expiresAt.timeIntervalSince1970), "iat": Int(expiresAt.timeIntervalSince1970) - 3600,
        ]
        if let email { claims["email"] = email }
        if let nonce { claims["nonce"] = nonce }
        if let authorizedParty { claims["azp"] = authorizedParty }
        if let planType { claims["https://api.openai.com/auth"] = ["chatgpt_plan_type": planType] }
        let head = Self.base64URL((try? JSONSerialization.data(withJSONObject: header)) ?? Data())
        let body = Self.base64URL((try? JSONSerialization.data(withJSONObject: claims)) ?? Data())
        let input = Data("\(head).\(body)".utf8)
        var signature =
            SecKeyCreateSignature(
                privateKey, .rsaSignatureMessagePKCS1v15SHA256, input as CFData, nil) as Data? ?? Data()
        if tamper, !signature.isEmpty { signature[signature.count / 2] ^= 0xFF }
        return "\(head).\(body).\(Self.base64URL(signature))"
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Reads the modulus and exponent out of a PKCS#1 `RSAPublicKey`.
    private static func parsePKCS1(_ der: Data) -> (Data, Data) {
        let bytes = [UInt8](der)
        var index = 0
        func readLength() -> Int {
            let first = Int(bytes[index])
            index += 1
            if first < 0x80 { return first }
            let count = first & 0x7F
            var value = 0
            for _ in 0..<count {
                value = (value << 8) | Int(bytes[index])
                index += 1
            }
            return value
        }
        func readInteger() -> Data {
            index += 1  // 0x02
            let length = readLength()
            let slice = bytes[index..<index + length]
            index += length
            return Data(slice.drop { $0 == 0 })
        }
        index += 1  // 0x30
        _ = readLength()
        let modulus = readInteger()
        let exponent = readInteger()
        return (modulus, exponent)
    }
}
