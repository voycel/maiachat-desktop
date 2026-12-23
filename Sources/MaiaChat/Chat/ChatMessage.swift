import AppKit
import MaiaCore

struct ChatMessage: Identifiable {
    let id: String
    let role: String
    var text: String
    var reasoning = ""
    var tools: [ToolStep] = []
    var computer: ComputerPreview?
    var images: [NSImage] = []
    /// The images as sent, so Regenerate can resend them.
    var sentImages: [ChatRequest.Image] = []
    var agentName: String?
    var error: String?
    var startedAt: Date?
    var finishedAt: Date?

    var isUser: Bool { role == "user" }

    init(id: String, role: String, text: String, images: [NSImage] = [], sentImages: [ChatRequest.Image] = [],
         agentName: String? = nil, startedAt: Date? = nil) {
        self.id = id
        self.role = role
        self.text = text
        self.images = images
        self.sentImages = sentImages
        self.agentName = agentName
        self.startedAt = startedAt
    }

    /// A message from the server's history; the computer card comes from its metadata.
    init(stored: ConversationDetail.Message, agentName fallback: String) {
        self.init(id: stored.id, role: stored.role, text: stored.content ?? "", agentName: stored.metadata?.agentName)
        let steps = stored.metadata?.computerSteps ?? []
        if let computer = steps.last?.computer, let computerId = computer.id {
            self.computer = ComputerPreview(
                computerId: computerId,
                name: computer.name ?? fallback,
                screenshotId: steps.last(where: { $0.screenshot?.id != nil })?.screenshot?.id,
                steps: steps.count
            )
        }
    }
}
