import Foundation
import Testing
@testable import MaiaCore

struct APIErrorTests {
    @Test func shouldTreatAsSessionLossWhenUnauthorizedHasNoCodeOrAnyCase() {
        #expect(APIError.isSessionLoss(status: 401, body: Data()))
        #expect(APIError.isSessionLoss(status: 401, body: Data(#"{"code":"UNAUTHORIZED"}"#.utf8)))
        #expect(APIError.isSessionLoss(status: 401, body: Data(#"{"error":"Unauthorized","code":"unauthorized"}"#.utf8)))
    }

    @Test func shouldDetectCredentialErrorsForActionCard() {
        #expect(APIError(status: 401, message: "Missing key", code: "CREDENTIAL_MISSING").isCredentialIssue)
        #expect(APIError(status: 401, message: "Account not linked", code: "ACCOUNT_NOT_CONNECTED").isCredentialIssue)
        #expect(APIError.isCredentialMessage("No valid API key configured for OpenRouter."))
        #expect(!APIError.isCredentialMessage("The connection timed out."))
    }

    @Test func shouldKeepSessionWhenUnauthorizedIsAMissingProviderKey() {
        #expect(!APIError.isSessionLoss(status: 401, body: Data(#"{"code":"CREDENTIAL_MISSING"}"#.utf8)))
        #expect(!APIError.isSessionLoss(status: 401, body: Data(#"{"code":"ACCOUNT_NOT_CONNECTED"}"#.utf8)))
        #expect(!APIError.isSessionLoss(status: 403, body: Data()))

        // Regression test: exact OpenAI-style 401 envelope returned by GET /api/v1/models without Bearer API key.
        let gateway401 = Data(#"{"error":{"message":"Missing API key. Provide it as a Bearer token or x-api-key header.","type":"authentication_error","code":"missing_api_key"}}"#.utf8)
        #expect(APIError.code(from: gateway401) == "missing_api_key")
        #expect(APIError.message(status: 401, body: gateway401).contains("Missing API key"))
        #expect(!APIError.isSessionLoss(status: 401, body: gateway401))
    }

    @Test func shouldUseServerMessageWhenBodyHasOne() {
        let body = Data(#"{"error":"Add an OpenAI key in Settings."}"#.utf8)
        #expect(APIError.message(status: 401, body: body) == "Add an OpenAI key in Settings.")
    }

    @Test func shouldExplainStatusWhenBodyHasNoMessage() {
        #expect(APIError.message(status: 429, body: Data()) == "Too many requests. Try again in a minute.")
        #expect(APIError.message(status: 502, body: Data(#"{"message":"  "}"#.utf8)) == "MaiaChat had a problem. Try again shortly.")
        #expect(APIError.message(status: 418, body: Data()) == "Request failed (418).")
    }
}
