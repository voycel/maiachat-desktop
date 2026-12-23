import Testing
@testable import MaiaCore

struct PKCETests {
    @Test func shouldMatchRFC7636VectorWhenHashingVerifier() {
        // Arrange: the example from RFC 7636 appendix B.
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        // Act
        let challenge = PKCE.challenge(for: verifier)
        // Assert
        #expect(challenge == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func shouldMakeUnpaddedUrlSafeVerifierWhenGenerating() {
        // Act
        let verifier = PKCE.makeVerifier()
        // Assert
        #expect(verifier.count == 43)
        #expect(!verifier.contains("=") && !verifier.contains("+") && !verifier.contains("/"))
        #expect(verifier != PKCE.makeVerifier())
    }
}
