import CryptoKit
import Foundation

/// A P-256 key that signs DPoP proofs (RFC 9449). With DPoP, Google binds the
/// refresh token to this key: a copy of the token is useless on another
/// device. Google binds refresh tokens only; access tokens stay "Bearer".
public protocol DPoPKey: Sendable {
    /// The public key, uncompressed: 0x04, then x and y, 32 bytes each.
    var publicKeyX963: Data { get }
    /// An ES256 signature of the message, raw r and s: 64 bytes.
    func sign(_ message: Data) throws -> Data
}

/// A key in memory. Used by the tests, and as nothing else.
public struct SoftwareDPoPKey: DPoPKey {
    public let privateKey: P256.Signing.PrivateKey

    public init(privateKey: P256.Signing.PrivateKey = P256.Signing.PrivateKey()) {
        self.privateKey = privateKey
    }

    public var publicKeyX963: Data { privateKey.publicKey.x963Representation }

    public func sign(_ message: Data) throws -> Data {
        try privateKey.signature(for: message).rawRepresentation
    }
}

/// A key in the Secure Enclave: the private part never leaves the chip. What
/// Holds keeps in the Keychain is a wrapped handle that works only on this
/// device.
public struct SecureEnclaveDPoPKey: DPoPKey, @unchecked Sendable {
    private let key: SecureEnclave.P256.Signing.PrivateKey

    public static var isAvailable: Bool { SecureEnclave.isAvailable }

    public init() throws {
        do { key = try SecureEnclave.P256.Signing.PrivateKey() } catch { throw GoogleError.deviceKey }
    }

    public init(handle: Data) throws {
        do { key = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: handle) } catch { throw GoogleError.deviceKey }
    }

    /// The wrapped handle for the Keychain.
    public var handle: Data { key.dataRepresentation }

    public var publicKeyX963: Data { key.publicKey.x963Representation }

    public func sign(_ message: Data) throws -> Data {
        do { return try key.signature(for: message).rawRepresentation } catch { throw GoogleError.deviceKey }
    }
}

/// The proof sent in the "DPoP" header of a token request.
public enum DPoPProof {
    /// A signed JWT: header with the public key, then what is being asked
    /// (method and address), when, a one-time id, and Google's nonce if it
    /// gave one. Google's guide: ES256, P-256, signature as raw r and s.
    public static func make(key: DPoPKey, method: String, url: URL, jti: String, nonce: String?, now: Date) throws -> String {
        let point = key.publicKeyX963
        guard point.count == 65, point.first == 0x04 else { throw GoogleError.deviceKey }
        let jwk: [String: Any] = [
            "kty": "EC",
            "crv": "P-256",
            "x": Base64URL.encode(point.subdata(in: 1..<33)),
            "y": Base64URL.encode(point.subdata(in: 33..<65)),
        ]
        let header: [String: Any] = ["typ": "dpop+jwt", "alg": "ES256", "jwk": jwk]
        var payload: [String: Any] = [
            "jti": jti,
            "htm": method,
            "htu": target(of: url),
            "iat": Int(now.timeIntervalSince1970),
        ]
        if let nonce { payload["nonce"] = nonce }
        let input = try json(header) + "." + json(payload)
        let signature = try key.sign(Data(input.utf8))
        guard signature.count == 64 else { throw GoogleError.deviceKey }
        return input + "." + Base64URL.encode(signature)
    }

    /// For the code exchange Google wants the hash of the code as the id.
    public static func jti(forCode code: String) -> String {
        Base64URL.encode(Data(SHA256.hash(data: Data(code.utf8))))
    }

    /// A fresh id for any other request.
    public static func randomJTI() throws -> String {
        Base64URL.encode(try RandomBytes.make(16))
    }

    /// The address without query and fragment, as RFC 9449 asks.
    static func target(of url: URL) -> String {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.query = nil
        parts?.fragment = nil
        return parts?.string ?? url.absoluteString
    }

    private static func json(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        return Base64URL.encode(data)
    }
}
