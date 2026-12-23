/// One event of /api/chat's UI message stream (AI SDK v6 SSE), reduced to what the app shows.
public enum StreamEvent: Equatable, Sendable {
    case text(String)
    case reasoning(String)
    case toolStarted(id: String, name: String)
    case toolInput(id: String, name: String, summary: String)
    case toolFinished(id: String, summary: String, failed: Bool)
    case progress(title: String, detail: String?)
    case computerStep(computerId: String, computerName: String, screenshotId: String?, action: String?)
    case agent(String)
    case failed(String)
    case done
}
