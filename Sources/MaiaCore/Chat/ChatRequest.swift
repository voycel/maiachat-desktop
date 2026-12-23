/// Builds the /api/chat body the web app sends, so native chats behave the same on the server.
public enum ChatRequest {
    /// An image already uploaded through /api/chat/images.
    public struct Image: Sendable {
        public let uploaded: UploadedImage
        public let filename: String

        public init(uploaded: UploadedImage, filename: String) {
            self.uploaded = uploaded
            self.filename = filename
        }
    }

    /// The user message as AI SDK UI parts: the text, then one file part per image.
    public static func userMessage(id: String, text: String, images: [Image]) -> [String: Any] {
        var parts: [[String: Any]] = [["type": "text", "text": text.isEmpty ? "Describe this image" : text]]
        parts += images.map { ["type": "file", "mediaType": "image/jpeg", "filename": $0.filename, "url": $0.uploaded.url] }
        return ["id": id, "role": "user", "parts": parts]
    }

    public static func body(
        message: [String: Any], conversationId: String, model: String?, chatRequestId: String, images: [Image]
    ) -> [String: Any] {
        var body: [String: Any] = [
            "messages": [message],
            "conversationId": conversationId,
            "chatRequestId": chatRequestId,
            "chatMode": "agent",
            "interactionMode": "agent",
            "continuationPolicy": "foreground",
            "toolsEnabled": true,
            "skillsEnabled": true,
            "memoryEnabled": true,
        ]
        if let model { body["model"] = model }
        if !images.isEmpty {
            body["imageS3Keys"] = images.map { ["s3Key": $0.uploaded.s3Key, "mediaType": "image/jpeg", "filename": $0.filename] }
        }
        return body
    }

    /// The first text part, used to title a new conversation.
    public static func text(of message: [String: Any]) -> String {
        ((message["parts"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
    }
}
