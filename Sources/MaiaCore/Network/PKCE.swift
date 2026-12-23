import CryptoKit
import Foundation

/// RFC 7636 proof key for the Google sign-in handoff: the browser only ever sees the challenge.
public enum PKCE {
    public static func makeVerifier() -> String {
        // SystemRandomNumberGenerator is cryptographically secure on Apple platforms.
        base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }))
    }

    public static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacing("+", with: "-")
            .replacing("/", with: "_")
            .replacing("=", with: "")
    }
}
