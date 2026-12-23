/// One tool call inside a reply, shown as a step line under the agent's name.
struct ToolStep: Identifiable, Equatable {
    enum Status { case running, done, failed }

    let id: String
    let name: String
    var summary = ""
    var status = Status.running
}
