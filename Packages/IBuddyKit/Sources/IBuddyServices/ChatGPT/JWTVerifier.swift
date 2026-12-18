public import Foundation
internal import Security

/// One public key from a JWKS document.
public struct JSONWebKey: Sendable, Hashable, Decodable {
    /// The key type.
    ///
    /// Only `RSA` is used.
    public let kty: String
    /// The key id the token's header names.
    public let kid: String?
    /// The RSA modulus, URL-safe Base64 (`n` in the JWKS document).
    public let modulus: String?
    /// The RSA exponent, URL-safe Base64 (`e` in the JWKS document).
    public let exponent: String?

    enum CodingKeys: String, CodingKey {
        case kty, kid
        case modulus = "n"
        case exponent = "e"
    }

    /// Creates a key description.
    public init(kty: String, kid: String?, modulus: String?, exponent: String?) {
        self.kty = kty
        self.kid = kid
        self.modulus = modulus
        self.exponent = exponent
    }
}

/// The claims of a verified ID token that IBuddy uses.
public struct IDTokenClaims: Sendable, Hashable {
    /// The account's stable subject id.
    public let subject: String
    /// The account's email, when the token has one.
    public let email: String?
}

/// Why an ID token was refused.
public enum JWTError: Error, Sendable, Hashable {
    /// The token isn't three Base64URL parts with JSON in the first two.
    case malformed
    /// The header names an algorithm other than RS256.
    case unsupportedAlgorithm
    /// No key in the set matches the token's `kid`.
    case unknownKey
    /// The signature doesn't match the key.
    case badSignature
    /// The issuer isn't the expected one.
    case wrongIssuer
    /// The audience doesn't include the expected client.
    case wrongAudience
    /// The token has expired.
    case expired
    /// The nonce isn't the one IBuddy sent.
    case wrongNonce
}

/// Checks an OpenID Connect ID token: its RS256 signature, issuer, audience, expiry and nonce.
public struct JWTVerifier: Sendable {
    /// What the token must say.
    public struct Expectations: Sendable {
        /// The issuer the sign-in configuration named.
        public var issuer: String
        /// The client id the token must be issued to.
        public var audience: String
        /// The nonce IBuddy sent.
        public var nonce: String
        /// The time to check expiry against.
        public var now: Date
        /// How far past `exp` a token is still accepted, in seconds.
        public var leeway: TimeInterval

        /// Creates the expectations.
        public init(issuer: String, audience: String, nonce: String, now: Date, leeway: TimeInterval = 60) {
            self.issuer = issuer
            self.audience = audience
            self.nonce = nonce
            self.now = now
            self.leeway = leeway
        }
    }

    /// Creates a verifier.
    public init() {}

    /// Verifies `token` against `keys`.
    ///
    /// The signature is checked first, so nothing in an unsigned token is trusted.
    public func verify(_ token: String, keys: [JSONWebKey], expectations: Expectations) throws -> IDTokenClaims {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3,
            let headerData = Data(base64URLEncoded: parts[0]),
            let payloadData = Data(base64URLEncoded: parts[1]),
            let signature = Data(base64URLEncoded: parts[2]),
            let header = try? JSONDecoder().decode(Header.self, from: headerData)
        else { throw JWTError.malformed }
        guard header.alg == "RS256" else { throw JWTError.unsupportedAlgorithm }
        guard let jwk = keys.first(where: { $0.kty == "RSA" && $0.kid == header.kid && header.kid != nil }),
            let key = Self.publicKey(from: jwk)
        else { throw JWTError.unknownKey }
        let signed = Data("\(parts[0]).\(parts[1])".utf8)
        guard
            SecKeyVerifySignature(
                key, .rsaSignatureMessagePKCS1v15SHA256, signed as CFData, signature as CFData, nil)
        else { throw JWTError.badSignature }

        guard let claims = try? JSONDecoder().decode(Claims.self, from: payloadData) else { throw JWTError.malformed }
        guard claims.iss == expectations.issuer else { throw JWTError.wrongIssuer }
        guard claims.aud.contains(expectations.audience) else { throw JWTError.wrongAudience }
        // OIDC Core 3.1.3.7: a token issued to another party names it in `azp`.
        if let azp = claims.azp, azp != expectations.audience { throw JWTError.wrongAudience }
        guard Date(timeIntervalSince1970: claims.exp + expectations.leeway) > expectations.now else {
            throw JWTError.expired
        }
        guard let nonce = claims.nonce, Self.constantTimeEqual(nonce, expectations.nonce) else {
            throw JWTError.wrongNonce
        }
        return IDTokenClaims(subject: claims.sub, email: claims.email)
    }

    private struct Header: Decodable {
        let alg: String
        let kid: String?
    }

    private struct Claims: Decodable {
        let iss: String
        let aud: [String]
        let exp: TimeInterval
        let sub: String
        let email: String?
        let nonce: String?
        let azp: String?

        enum CodingKeys: String, CodingKey { case iss, aud, exp, sub, email, nonce, azp }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            iss = try container.decode(String.self, forKey: .iss)
            if let list = try? container.decode([String].self, forKey: .aud) {
                aud = list
            } else {
                aud = [try container.decode(String.self, forKey: .aud)]
            }
            exp = try container.decode(TimeInterval.self, forKey: .exp)
            sub = try container.decode(String.self, forKey: .sub)
            email = try container.decodeIfPresent(String.self, forKey: .email)
            nonce = try container.decodeIfPresent(String.self, forKey: .nonce)
            azp = try container.decodeIfPresent(String.self, forKey: .azp)
        }
    }

    /// Compares two strings without stopping at the first difference.
    static func constantTimeEqual(_ lhs: String, _ rhs: String) -> Bool {
        let left = Array(lhs.utf8)
        let right = Array(rhs.utf8)
        var difference = left.count ^ right.count
        for index in 0..<max(left.count, right.count) {
            difference |= Int(index < left.count ? left[index] : 0) ^ Int(index < right.count ? right[index] : 0)
        }
        return difference == 0
    }

    /// The RSA public key for `jwk`, built from its modulus and exponent as a PKCS#1 key.
    static func publicKey(from jwk: JSONWebKey) -> SecKey? {
        guard let modulus = jwk.modulus.flatMap({ Data(base64URLEncoded: $0) }),
            let exponent = jwk.exponent.flatMap({ Data(base64URLEncoded: $0) })
        else { return nil }
        let der = DER.sequence(DER.integer(modulus) + DER.integer(exponent))
        let attributes: [CFString: Any] = [
            kSecAttrKeyType: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass: kSecAttrKeyClassPublic,
        ]
        return SecKeyCreateWithData(der as CFData, attributes as CFDictionary, nil)
    }
}

/// The few DER encodings an RSA public key needs.
enum DER {
    static func length(_ count: Int) -> Data {
        if count < 0x80 { return Data([UInt8(count)]) }
        var bytes: [UInt8] = []
        var rest = count
        while rest > 0 {
            bytes.insert(UInt8(rest & 0xFF), at: 0)
            rest >>= 8
        }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }

    static func integer(_ magnitude: Data) -> Data {
        var bytes = Array(magnitude.drop { $0 == 0 })
        if bytes.isEmpty { bytes = [0] }
        if bytes[0] & 0x80 != 0 { bytes.insert(0, at: 0) }
        return Data([0x02]) + length(bytes.count) + Data(bytes)
    }

    static func sequence(_ content: Data) -> Data {
        Data([0x30]) + length(content.count) + content
    }
}
