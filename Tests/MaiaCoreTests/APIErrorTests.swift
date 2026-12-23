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
