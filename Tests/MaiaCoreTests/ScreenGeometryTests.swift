import CoreGraphics
import Testing
@testable import MaiaCore

struct ScreenGeometryTests {
    @Test func shouldMapToFractionsWhenClickIsOnThePicture() throws {
        // Arrange: a 1600 × 900 screen in an 800 × 600 view is drawn 800 × 450, 75 pt from the top.
        let container = CGSize(width: 800, height: 600)
        let image = CGSize(width: 1600, height: 900)
        // Act
        let point = try #require(ScreenGeometry.normalized(CGPoint(x: 400, y: 75 + 225), in: container, image: image))
        // Assert
        #expect(abs(point.x - 0.5) < 0.0001)
        #expect(abs(point.y - 0.5) < 0.0001)
    }

    @Test func shouldIgnoreClickWhenItLandsInTheLetterbox() {
        let point = ScreenGeometry.normalized(CGPoint(x: 400, y: 20), in: CGSize(width: 800, height: 600), image: CGSize(width: 1600, height: 900))
        #expect(point == nil)
    }

    @Test func shouldIgnoreClickWhenThereIsNoPicture() {
        #expect(ScreenGeometry.normalized(.zero, in: CGSize(width: 10, height: 10), image: .zero) == nil)
    }
}
