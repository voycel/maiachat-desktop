/// PATCH /api/command-approvals/{id}. Approving also runs the command, and that can still fail.
public struct ApprovalDecision: Decodable, Sendable {
    public let success: Bool?
    public let approval: Approval?

    public func notice(approve: Bool) -> String {
        if !approve { return "Denied." }
        if success ?? true { return "Approved. The command ran." }
        return "Approved, but the command didn't run: \(approval?.error ?? "unknown error")"
    }
}
