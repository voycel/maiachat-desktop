import Foundation
import MaiaCore

/// Timeline entry rendered in Code Studio's scrollable message stream.
enum StudioMessageStreamEntry: Identifiable {
    case single(LocalChatMessage)
    case toolPhaseGroup(id: String, roleLabel: String, messages: [LocalChatMessage])
    case compactionCheckpoint(CompactionResult)

    var id: String {
        switch self {
        case .single(let msg): msg.id
        case .toolPhaseGroup(let id, _, _): id
        case .compactionCheckpoint(let result): "compact-\(result.id)"
        }
    }
}

/// Compact tool-name badge summary shown on intermediate assistant turns (never exposing raw
/// shell commands or file contents in the chat timeline).
struct StudioToolCallBadge: Equatable, Identifiable {
    let name: String
    let count: Int

    var id: String { name }

    var label: String {
        count > 1 ? "\(name) ×\(count)" : name
    }
}

/// Pure grouping and formatting helpers for Code Studio's message timeline.
///
/// Design invariant:
/// - Assistant turns that include user-facing progress narration (`content`) are NEVER collapsed
///   into hidden phase groups so users retain a complete, scrollable picture of what the agent did.
/// - Reasoning-bearing turns are also kept visible whenever `showReasoning` is enabled.
/// - Only 3+ consecutive silent tool-only turns (empty narrative, and reasoning hidden or empty)
///   collapse into a quiet `StudioToolPhaseGroupView` summary pill.
enum StudioMessageStreamGrouper {
    static func parseAuthorRole(for msg: LocalChatMessage) -> (role: String?, routeLabel: String) {
        if let author = msg.authorLabel, !author.isEmpty {
            if author.hasPrefix("Orchestrator · ") {
                return ("Orchestrator", String(author.dropFirst("Orchestrator · ".count)))
            }
            if author == "Orchestrator" {
                return ("Orchestrator", msg.telemetry?.modelID ?? "Orchestrator")
            }
            if author.hasPrefix("Coder · ") {
                return ("Coder", String(author.dropFirst("Coder · ".count)))
            }
            if author == "Coder" {
                return ("Coder", msg.telemetry?.modelID ?? "Coder")
            }
            return (nil, author)
        }
        if let engineID = msg.telemetry?.engineID {
            let name = EngineDescriptor.descriptor(for: engineID).displayName
            if let model = msg.telemetry?.modelID { return (nil, "\(name) · \(model)") }
            return (nil, name)
        }
        if let model = msg.telemetry?.modelID { return (nil, model) }
        return (nil, "Assistant")
    }

    static func summarizeToolCalls(_ calls: [LocalToolCall]) -> [StudioToolCallBadge] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for call in calls {
            if counts[call.name] == nil {
                order.append(call.name)
            }
            counts[call.name, default: 0] += 1
        }
        return order.map { name in
            StudioToolCallBadge(name: name, count: counts[name] ?? 1)
        }
    }

    static func group(
        messages: [LocalChatMessage],
        compactionHistory: [CompactionResult] = [],
        activeCompactionResult: CompactionResult? = nil,
        showReasoning: Bool = false,
        disableGrouping: Bool = false
    ) -> [StudioMessageStreamEntry] {
        let visible = messages.filter { $0.role != .system && $0.role != .tool }
        var entries: [StudioMessageStreamEntry] = []
        var runBuffer: [LocalChatMessage] = []
        var bufferRoleLabel = ""

        let checkpointsByBoundaryID: [String: CompactionResult] = Dictionary(
            compactionHistory.compactMap { result in
                guard let boundary = result.compactedUpToMessageID else { return nil }
                return (boundary, result)
            },
            uniquingKeysWith: { _, newer in newer }
        )
        var emittedCheckpointIDs = Set<String>()

        func flushBuffer() {
            guard !runBuffer.isEmpty else { return }
            if runBuffer.count >= 3, let first = runBuffer.first {
                entries.append(.toolPhaseGroup(
                    id: "tool-group-\(first.id)",
                    roleLabel: bufferRoleLabel,
                    messages: runBuffer
                ))
            } else {
                for m in runBuffer {
                    entries.append(.single(m))
                }
            }
            for m in runBuffer {
                if let cp = checkpointsByBoundaryID[m.id], emittedCheckpointIDs.insert(cp.id).inserted {
                    entries.append(.compactionCheckpoint(cp))
                }
            }
            runBuffer = []
            bufferRoleLabel = ""
        }

        for msg in visible {
            let roleInfo = parseAuthorRole(for: msg)
            let hasToolCalls = !(msg.toolCalls ?? []).isEmpty
            let hasNarrativeText = !msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasVisibleReasoning = showReasoning
                && !(msg.reasoning ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let isCollapsibleToolTurn = !disableGrouping
                && msg.role == .assistant
                && roleInfo.role != "Orchestrator"
                && hasToolCalls
                && !hasNarrativeText
                && !hasVisibleReasoning

            if isCollapsibleToolTurn {
                let label: String = {
                    if let role = roleInfo.role {
                        return role == "Coder" ? "Local Coder" : role
                    }
                    return roleInfo.routeLabel
                }()
                if !runBuffer.isEmpty && label != bufferRoleLabel {
                    flushBuffer()
                }
                bufferRoleLabel = label
                runBuffer.append(msg)
            } else {
                flushBuffer()
                entries.append(.single(msg))
                if let cp = checkpointsByBoundaryID[msg.id], emittedCheckpointIDs.insert(cp.id).inserted {
                    entries.append(.compactionCheckpoint(cp))
                }
            }
        }
        flushBuffer()

        // If a compaction checkpoint's boundary was a hidden `.tool` message, surface the latest active checkpoint cleanly.
        if let activeCP = activeCompactionResult, !emittedCheckpointIDs.contains(activeCP.id) {
            entries.append(.compactionCheckpoint(activeCP))
        }
        return entries
    }
}
