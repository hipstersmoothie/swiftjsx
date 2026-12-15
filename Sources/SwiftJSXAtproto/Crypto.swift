import CryptoKit
import Foundation

// The encodings and keys atproto needs from a client: base64url, base58btc, P-256
// did:keys (space credentials are bound to one), and ES256 JWTs (DPoP proofs).

public enum Base64URL {
    public static func encode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    public static func decode(_ text: String) -> Data? {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        s += String(repeating: "=", count: (4 - s.count % 4) % 4)
        return Data(base64Encoded: s)
    }
}

public enum Base58 {
    static let alphabet = Array("123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz".utf8)

    public static func encode(_ data: Data) -> String {
        var digits: [UInt8] = []  // base 58, least significant first
        for byte in data {
            var carry = Int(byte)
            for i in digits.indices {
                carry += Int(digits[i]) << 8
                digits[i] = UInt8(carry % 58)
                carry /= 58
            }
            while carry > 0 {
                digits.append(UInt8(carry % 58))
                carry /= 58
            }
        }
        let zeros = data.prefix { $0 == 0 }.count
        return String(decoding: Array(repeating: alphabet[0], count: zeros) + digits.reversed().map { alphabet[Int($0)] }, as: UTF8.self)
    }
}

/// A P-256 key pair, as atproto uses it: `did:key` identifiers and compact (r‖s) signatures.
public struct P256Key: Sendable {
    public let privateKey: P256.Signing.PrivateKey

    public init() { privateKey = P256.Signing.PrivateKey() }
    public init(raw: Data) throws { privateKey = try P256.Signing.PrivateKey(rawRepresentation: raw) }

    public var raw: Data { privateKey.rawRepresentation }

    /// `did:key:zDn…`: multicodec p256-pub (0x1200) and the compressed point, base58btc.
    public var didKey: String {
        "did:key:z" + Base58.encode(Data([0x80, 0x24]) + privateKey.publicKey.compressedRepresentation)
    }

    /// 64 bytes, r‖s, low-S (as atproto signs).
    public func sign(_ data: Data) throws -> Data {
        let signature = try privateKey.signature(for: data).rawRepresentation
        return Self.lowS(signature)
    }

    /// The public key as a JWK (for DPoP proof headers).
    public var publicJWK: [String: String] {
        let x963 = privateKey.publicKey.x963Representation  // 0x04 ‖ x ‖ y
        return ["kty": "EC", "crv": "P-256",
                "x": Base64URL.encode(x963.subdata(in: 1..<33)),
                "y": Base64URL.encode(x963.subdata(in: 33..<65))]
    }

    // n, the P-256 group order, and n/2: signatures with s > n/2 are flipped to n - s.
    private static let order: [UInt8] = [0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
                                         0xBC, 0xE6, 0xFA, 0xAD, 0xA7, 0x17, 0x9E, 0x84, 0xF3, 0xB9, 0xCA, 0xC2, 0xFC, 0x63, 0x25, 0x51]
    private static let halfOrder: [UInt8] = [0x7F, 0xFF, 0xFF, 0xFF, 0x80, 0x00, 0x00, 0x00, 0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
                                             0xDE, 0x73, 0x7D, 0x56, 0xD3, 0x8B, 0xCF, 0x42, 0x79, 0xDC, 0xE5, 0x61, 0x7E, 0x31, 0x92, 0xA8]

    static func lowS(_ signature: Data) -> Data {
        let r = Array(signature.prefix(32)), s = Array(signature.suffix(32))
        guard s.lexicographicallyPrecedes(halfOrder) == false, s != halfOrder else { return signature }
        // n - s, big-endian
        var result = [UInt8](repeating: 0, count: 32)
        var borrow = 0
        for i in stride(from: 31, through: 0, by: -1) {
            var d = Int(order[i]) - Int(s[i]) - borrow
            borrow = d < 0 ? 1 : 0
            if d < 0 { d += 256 }
            result[i] = UInt8(d)
        }
        return Data(r + result)
    }
}

public enum JWT {
    /// A compact ES256 JWT.
    public static func es256(header: [String: Any], payload: [String: Any], key: P256Key) throws -> String {
        var header = header
        header["alg"] = "ES256"
        let encode = { (object: [String: Any]) throws -> String in
            Base64URL.encode(try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]))
        }
        let input = try encode(header) + "." + encode(payload)
        return input + "." + Base64URL.encode(try key.sign(Data(input.utf8)))
    }

    /// The payload of a JWT, unverified (for reading what a server sent back about itself).
    public static func payload(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count == 3, let data = Base64URL.decode(String(parts[1])) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}

public enum Random {
    /// URL-safe random text (PKCE verifiers, state, jti).
    public static func token(bytes: Int = 32) -> String {
        Base64URL.encode(Data((0..<bytes).map { _ in UInt8.random(in: 0...255) }))
    }
}

extension Data {
    var sha256: Data { Data(SHA256.hash(data: self)) }
}
