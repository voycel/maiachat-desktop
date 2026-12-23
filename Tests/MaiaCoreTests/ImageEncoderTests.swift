import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import MaiaCore

struct ImageEncoderTests {
    @Test func shouldShrinkToLimitWhenImageIsLarge() throws {
        // Arrange: a 3000 × 1000 PNG.
        let png = try #require(Self.png(width: 3000, height: 1000))
        // Act
        let jpeg = try #require(ImageEncoder.jpeg(from: png))
        // Assert
        let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 2048)
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
    }

    @Test func shouldRejectDataWhenItIsNotAnImage() {
        #expect(ImageEncoder.jpeg(from: Data("not an image".utf8)) == nil)
    }

    @Test func shouldRenameToJpegWhenFileHadAnotherExtension() {
        #expect(ImageEncoder.jpegName(for: "Holiday photo.HEIC") == "Holiday photo.jpg")
        #expect(ImageEncoder.jpegName(for: "") == "image.jpg")
    }

    private static func png(width: Int, height: Int) -> Data? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(CGColor(red: 0.13, green: 0.31, blue: 0.66, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
