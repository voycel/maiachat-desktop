/// POST /api/chat/images: where the server stored an attached image.
public struct UploadedImage: Decodable, Hashable, Sendable {
    public let url: String
    public let s3Key: String
}
