import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Prepares a picked image for /api/chat/images, which only takes png, jpeg, gif and webp:
/// at most 2048 px on the long side, re-encoded as JPEG at 85 %, rotated upright.
public enum ImageEncoder {
    public static let maxSide = 2048

    public static func jpeg(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    /// The JSON body for /api/chat/images.
    public static func uploadBody(jpeg: Data, filename: String) -> [String: Any] {
        ["dataUrl": "data:image/jpeg;base64," + jpeg.base64EncodedString(), "mediaType": "image/jpeg", "filename": filename]
    }

    /// "Holiday photo.HEIC" becomes "Holiday photo.jpg".
    public static func jpegName(for filename: String) -> String {
        let stem = (filename as NSString).deletingPathExtension
        return (stem.isEmpty ? "image" : stem) + ".jpg"
    }
}
