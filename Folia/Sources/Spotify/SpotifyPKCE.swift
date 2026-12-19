import Foundation
import CommonCrypto
import Security

/// Spotify OAuth 2.0 PKCE（RFC 7636）：verifier 64 随机字节 base64url，challenge = S256(verifier) base64url。
enum SpotifyPKCE {

    static func generateVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 64)
        let rc = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        if rc != errSecSuccess {
            var rng = SystemRandomNumberGenerator()
            for i in bytes.indices { bytes[i] = UInt8(rng.next() & 0xFF) }
        }
        return base64url(Data(bytes))
    }

    static func challenge(verifier: String) -> String {
        let data = Data(verifier.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = data.withUnsafeBytes { CC_SHA256($0.baseAddress, CC_LONG(data.count), &digest) }
        return base64url(Data(digest))
    }

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
