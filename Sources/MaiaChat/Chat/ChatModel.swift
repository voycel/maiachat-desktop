import AppKit
import MaiaCore
import Observation
import UniformTypeIdentifiers

/// One open chat: its messages, the live stream and any approval waiting on the user.
/// A port of the Android ChatController, so both apps behave the same against the server.
@Observable @MainActor
final class ChatModel {
    let agent: AgentRef
    private(set) var conversationId: String?
    private(set) var messages: [ChatMessage] = []
    private(set) var title: String?
    var model: String?
    private(set) var streaming = false
    private(set) var liveStep: String?
    private(set) var loading: Bool
    private(set) var approval: Approval?
    private(set) var pendingQuestions: [QuestionCard] = []
    private(set) var pendingSecrets: [SecretRequestItem] = []
    var notice: String?
    private(set) var attachments: [Attachment] = []
    private(set) var uploads = 0
    var draft = ""

    var uploading: Bool { uploads > 0 }
    var lastReply: ChatMessage? { messages.last { !$0.isUser } }

    @ObservationIgnored weak var app: AppModel?
    @ObservationIgnored private let api: APIClient
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var requestId: String?
    /// The live run's token. Stop clears it, so a cancelled run that ends late can't touch the next one.
    @ObservationIgnored private var run: UUID?
    @ObservationIgnored private var loaded = false
    /// Approvals already answered here, so the 3 s poll doesn't show them again before the server catches up.
    @ObservationIgnored private var answered: Set<String> = []

    init(api: APIClient, conversationId: String?, agent: AgentRef, model: String?) {
        self.api = api
        self.conversationId = conversationId
        self.agent = agent
        self.model = model
        loading = conversationId != nil
    }

    func load() async {
        guard let id = conversationId, !loaded, !streaming else { return }
        loaded = true
        do {
            let envelope: ConversationDetail.Envelope = try await api.get("/api/conversations/\(id)", cache: true)
            if !streaming {
                title = envelope.conversation.title
                messages = envelope.conversation.messages
                    .filter { $0.role == "user" || $0.role == "assistant" }
                    .map { ChatMessage(stored: $0, agentName: agent.name) }
            }
            await refreshActiveCards(id)
        } catch {
            loaded = false
            notice = "Couldn't load this chat: \(error.localizedDescription)"
        }
        loading = false
    }

    func refreshActiveCards(_ conversation: String? = nil) async {
        guard let id = conversation ?? conversationId else { return }
        if let qPage: QuestionCard.Page = try? await api.get("/api/chat/questions?conversationId=\(id)&pending=true") {
            pendingQuestions = qPage.questions.filter(\.isPending)
        }
        if let sPage: SecretRequestItem.Page = try? await api.get("/api/secrets/requests?conversationId=\(id)&pending=true") {
            pendingSecrets = sPage.requests.filter(\.isPending)
        }
    }

    func removeQuestionCard(_ id: String) {
        pendingQuestions.removeAll { $0.id == id }
    }

    func removeSecretRequest(_ id: String) {
        pendingSecrets.removeAll { $0.id == id }
    }

    // MARK: Attachments

    func attach(_ urls: [URL]) {
        for url in urls { attach(url) }
    }

    func remove(_ attachment: Attachment) {
        attachments.removeAll { $0.id == attachment.id }
    }

    /// Images are shrunk and uploaded; text files go into the draft; anything else is refused.
    private func attach(_ url: URL) {
        let name = url.lastPathComponent
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .image) == true {
            uploads += 1
            Task {
                defer { uploads -= 1 }
                do {
                    let jpeg = try await Task.detached { () throws -> Data? in
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        return ImageEncoder.jpeg(from: try Data(contentsOf: url))
                    }.value
                    guard let jpeg, let preview = NSImage(data: jpeg) else {
                        notice = "\(name) isn't an image MaiaChat can read."
                        return
                    }
                    let filename = ImageEncoder.jpegName(for: name)
                    let uploaded: UploadedImage = try await api.send(
                        "POST", "/api/chat/images", body: ImageEncoder.uploadBody(jpeg: jpeg, filename: filename))
                    attachments.append(Attachment(image: .init(uploaded: uploaded, filename: filename), preview: preview))
                } catch {
                    notice = "Couldn't attach \(name): \(error.localizedDescription)"
                }
            }
        } else if type?.conforms(to: .text) == true || type?.conforms(to: .sourceCode) == true || type?.conforms(to: .json) == true {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), data.count <= 250_000, let text = String(data: data, encoding: .utf8) else {
                notice = "\(name) is over 250 KB or isn't UTF-8 text."
                return
            }
            let head = draft.replacing(/\s+$/, with: "")
            draft = (head + "\n\n\(name):\n```\n\(text)\n```").replacing(/^\s+/, with: "")
        } else {
            notice = "Only images and text/code files can be attached for now."
        }
    }

    // MARK: Sending

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(text.isEmpty && attachments.isEmpty), !streaming, !uploading else { return }
        let sent = attachments
        attachments = []
        draft = ""
        let images = sent.map(\.image)
        let id = UUID().uuidString.lowercased()
        messages.append(ChatMessage(id: id, role: "user", text: text, images: sent.map(\.preview), sentImages: images))
        if let model { app?.rememberModel(model) }
        stream(text: text, messageId: id, images: images)
    }

    /// Sends a structured continuation reply (e.g. from a Question Card or Secret Request Card).
    func sendDirect(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !streaming else { return }
        let id = UUID().uuidString.lowercased()
        messages.append(ChatMessage(id: id, role: "user", text: trimmed))
        if let model { app?.rememberModel(model) }
        stream(text: trimmed, messageId: id, images: [])
    }

    /// Drops the last reply and asks again with the same message.
    func regenerate() {
        guard !streaming, let index = messages.lastIndex(where: \.isUser) else { return }
        let user = messages[index]
        messages.removeSubrange((index + 1)...)
        stream(text: user.text, messageId: user.id, images: user.sentImages)
    }

    func stop() {
        guard streaming else { return }
        run = nil
        streamTask?.cancel()
        if let requestId, let conversationId {
            let body = ["chatRequestId": requestId, "conversationId": conversationId]
            // Best effort: closing the stream already stops a foreground run on the server.
            Task { try? await api.sendRaw("POST", "/api/chat/abort", body: body) }
        }
        finish(nil, stopped: true)
    }

    func decide(approve: Bool) {
        guard let pending = approval else { return }
        approval = nil
        answered.insert(pending.id)
        Task {
            do {
                let decision: ApprovalDecision = try await api.send(
                    "PATCH", "/api/command-approvals/\(pending.id)", body: ["action": approve ? "approve" : "deny"])
                notice = decision.notice(approve: approve)
            } catch {
                notice = "Couldn't send your answer: \(error.localizedDescription)"
            }
        }
    }

    private func stream(text: String, messageId: String, images: [ChatRequest.Image]) {
        let started = Date.now
        messages.append(ChatMessage(id: "pending-\(started.timeIntervalSince1970)", role: "assistant", text: "",
                                    agentName: agent.name, startedAt: started))
        streaming = true
        liveStep = "Starting…"
        let token = UUID()
        run = token
        streamTask = Task {
            let conversation: String
            do {
                conversation = try await ensureConversation(text: text)
            } catch {
                if run == token { finish(error.localizedDescription) }
                return
            }
            let chatRequestId = UUID().uuidString.lowercased()
            requestId = chatRequestId
            let body = ChatRequest.body(
                message: ChatRequest.userMessage(id: messageId, text: text, images: images),
                conversationId: conversation, model: model, chatRequestId: chatRequestId, images: images)
            let watcher = Task { await watchApprovals(conversation) }
            var failure: String?
            do {
                for try await line in try await api.chatStream(body).lines {
                    guard run == token else { break }
                    guard let event = ChatStream.parse(line) else { continue }
                    if case .failed(let message) = event { failure = message } else { apply(event) }
                }
            } catch let error as APIError {
                failure = error.message
            } catch {
                failure = "The connection dropped. \(error.localizedDescription)"
            }
            watcher.cancel()
            if run == token { finish(failure) }
            await refreshActiveCards(conversation)
            app?.chatFinished()
        }
    }

    private func ensureConversation(text: String) async throws -> String {
        if let conversationId { return conversationId }
        let title = String(text.prefix(60))
        let created: Created = try await api.send("POST", "/api/conversations", body: ["title": title.isEmpty ? "New chat" : title])
        conversationId = created.conversation.id
        loaded = true
        self.title = title
        app?.conversationCreated(created.conversation.id, by: self)
        return created.conversation.id
    }

    private func watchApprovals(_ conversation: String) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            if let page: Approval.Page = try? await api.get("/api/command-approvals?status=pending") {
                approval = page.approvals.first { $0.conversationId == conversation && !answered.contains($0.id) }
            }
            await refreshActiveCards(conversation)
        }
    }

    private func apply(_ event: StreamEvent) {
        guard let index = messages.indices.last, !messages[index].isUser else { return }
        switch event {
        case .text(let delta):
            messages[index].text += delta
            liveStep = "Writing…"
        case .reasoning(let delta):
            messages[index].reasoning += delta
            liveStep = "Thinking…"
        case .toolStarted(let id, let name):
            liveStep = ChatStream.toolLabel(name)
            if !messages[index].tools.contains(where: { $0.id == id }) { messages[index].tools.append(ToolStep(id: id, name: name)) }
        case .toolInput(let id, let name, let summary):
            liveStep = [ChatStream.toolLabel(name), summary].filter { !$0.isEmpty }.joined(separator: " · ")
            if let tool = messages[index].tools.firstIndex(where: { $0.id == id }) {
                messages[index].tools[tool].summary = summary
            } else {
                messages[index].tools.append(ToolStep(id: id, name: name, summary: summary))
            }
        case .toolFinished(let id, let summary, let failed):
            if let tool = messages[index].tools.firstIndex(where: { $0.id == id }) {
                messages[index].tools[tool].status = failed ? .failed : .done
                if messages[index].tools[tool].summary.isEmpty { messages[index].tools[tool].summary = summary }
            }
        case .progress(let title, let detail):
            liveStep = [title, detail].compactMap { $0 }.joined(separator: " · ")
        case .computerStep(let computerId, let computerName, let screenshotId, let action):
            liveStep = "Using \(computerName)'s computer" + (action.map { " · \($0)" } ?? "")
            let previous = messages[index].computer
            messages[index].computer = ComputerPreview(computerId: computerId, name: computerName,
                                                       screenshotId: screenshotId ?? previous?.screenshotId,
                                                       steps: (previous?.steps ?? 0) + 1)
        case .agent(let name):
            messages[index].agentName = name
        case .failed, .done:
            break
        }
    }

    private func finish(_ error: String?, stopped: Bool = false) {
        if let index = messages.indices.last, !messages[index].isUser {
            messages[index].error = error ?? messages[index].error
            messages[index].finishedAt = .now
            for tool in messages[index].tools.indices where messages[index].tools[tool].status == .running {
                messages[index].tools[tool].status = .done
            }
            if stopped && messages[index].text.isEmpty { messages[index].text = "Stopped." }
        }
        streaming = false
        liveStep = nil
        approval = nil
        streamTask = nil
    }

    private struct Created: Decodable {
        struct Ref: Decodable { let id: String }
        let conversation: Ref
    }
}
