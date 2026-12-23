/// The session cookie the app sends on every request, as /api/native/v1/auth/exchange returns it.
public struct NativeSession: Codable, Sendable {
    public let cookieName: String
    public let cookieValue: String
    public let user: User?

    public init(cookieName: String, cookieValue: String, user: User?) {
        self.cookieName = cookieName
        self.cookieValue = cookieValue
        self.user = user
    }
}
