import Foundation
import Testing
@testable import MaiaCore

struct ServerURLTests {
    @Test func shouldDropTrailingSlashWhenServerIsHttps() {
        // Arrange
        let typed = " https://maiachat.com/ "
        // Act
        let url = APIClient.serverURL(from: typed)
        // Assert
        #expect(url == URL(string: "https://maiachat.com"))
    }

    @Test func shouldAllowPlainHttpWhenServerIsThisMac() {
        #expect(APIClient.serverURL(from: "http://localhost:3100") == URL(string: "http://localhost:3100"))
        #expect(APIClient.serverURL(from: "http://127.0.0.1:3100/") == URL(string: "http://127.0.0.1:3100"))
    }

    @Test func shouldRefuseServerWhenItIsPlainHttpElsewhereOrNotAWebAddress() {
        // Arrange
        let typed = ["http://maiachat.com", "http://192.168.1.20:3100", "ftp://maiachat.com", "maiachat.com", ""]
        // Act
        let urls = typed.map(APIClient.serverURL(from:))
        // Assert
        #expect(urls.allSatisfy { $0 == nil })
    }
}
