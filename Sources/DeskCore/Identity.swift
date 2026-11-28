import Foundation
import Security
import CryptoKit

public enum Identity {
    public static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    public static func decode(_ string: String) throws -> Data {
        var value = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        value += String(repeating: "=", count: (4 - value.count % 4) % 4)
        guard let data = Data(base64Encoded: value) else { throw DeskError.message("登入資料格式不正確。") }
        return data
    }
    public static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw DeskError.message("無法建立安全登入流程。")
        }
        return base64URL(Data(bytes))
    }
    public static func challenge(_ verifier: String) -> String { base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    public static func validate(_ token: String, jwks: Data, clientID: String, nonce: String?, now: Date = Date()) throws -> [String: Any] {
        let failure = DeskError.message("無法驗證 ChatGPT 登入身分，請重新登入。")
        let parts = token.split(separator: ".").map(String.init)
        guard parts.count == 3,
              let header = try JSONSerialization.jsonObject(with: decode(parts[0])) as? [String: Any],
              let kid = header["kid"] as? String,
              let keys = (try JSONSerialization.jsonObject(with: jwks) as? [String: Any])?["keys"] as? [[String: Any]],
              let jwk = keys.first(where: { $0["kid"] as? String == kid }) else { throw failure }
        let message = Data((parts[0] + "." + parts[1]).utf8)
        let signature = try decode(parts[2])
        let algorithm = header["alg"] as? String
        guard jwk["use"] == nil || jwk["use"] as? String == "sig",
              jwk["alg"] == nil || jwk["alg"] as? String == algorithm else { throw failure }
        switch algorithm {
        case "RS256":
            guard jwk["kty"] as? String == "RSA", let n = jwk["n"] as? String, let e = jwk["e"] as? String else { throw failure }
            let der = tagged(0x30, integer(try decode(n)) + integer(try decode(e)))
            let attrs: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
            guard let key = SecKeyCreateWithData(der as CFData, attrs as CFDictionary, nil),
                  SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, message as CFData, signature as CFData, nil) else { throw failure }
        case "ES256":
            guard jwk["kty"] as? String == "EC", jwk["crv"] as? String == "P-256",
                  let x = jwk["x"] as? String, let y = jwk["y"] as? String else { throw failure }
            let key = try P256.Signing.PublicKey(x963Representation: Data([4]) + decode(x) + decode(y))
            guard try key.isValidSignature(P256.Signing.ECDSASignature(rawRepresentation: signature), for: message) else { throw failure }
        default: throw failure
        }
        guard let claims = try JSONSerialization.jsonObject(with: decode(parts[1])) as? [String: Any],
              claims["iss"] as? String == "https://auth.openai.com",
              let sub = claims["sub"] as? String, !sub.isEmpty,
              let exp = claims["exp"] as? Double, exp > now.timeIntervalSince1970 - 5,
              let iat = claims["iat"] as? Double, iat <= now.timeIntervalSince1970 + 5 else { throw failure }
        let audience = claims["aud"] as? [String] ?? (claims["aud"] as? String).map { [$0] } ?? []
        guard audience.contains(clientID), nonce == nil || claims["nonce"] as? String == nonce else { throw failure }
        if let nbf = claims["nbf"] as? Double, nbf > now.timeIntervalSince1970 + 5 { throw failure }
        return claims
    }
    private static func integer(_ bytes: Data) -> Data {
        var value = Data(bytes.drop(while: { $0 == 0 }))
        if value.isEmpty { value = Data([0]) }
        if value.first! & 0x80 != 0 { value.insert(0, at: 0) }
        return tagged(2, value)
    }
    private static func tagged(_ tag: UInt8, _ bytes: Data) -> Data {
        var length = bytes.count
        if length < 128 { return Data([tag, UInt8(length)]) + bytes }
        var encoded: [UInt8] = []
        while length > 0 { encoded.insert(UInt8(length & 255), at: 0); length >>= 8 }
        return Data([tag, 0x80 | UInt8(encoded.count)] + encoded) + bytes
    }
}
