import Foundation

/// Structured summary result produced by `SessionCompactor` (Hermes-style 3-stage context compaction).
public struct CompactionResult: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let summaryMarkdown: String
    public let beforeTokensEstimate: Int
    public let afterTokensEstimate: Int
    public let messagesCompacted: Int
    public let compactedUpToMessageID: String?
    public let compactedAt: Date
    public let summarizerModel: String
    public let usedLLMSummary: Bool
    public let focusInstructions: String?

    public init(
        id: String = UUID().uuidString,
        summaryMarkdown: String,
        beforeTokensEstimate: Int,
        afterTokensEstimate: Int,
        messagesCompacted: Int,
        compactedUpToMessageID: String? = nil,
        compactedAt: Date = Date(),
        summarizerModel: String,
        usedLLMSummary: Bool,
        focusInstructions: String? = nil
    ) {
        self.id = id
        self.summaryMarkdown = summaryMarkdown
        self.beforeTokensEstimate = max(0, beforeTokensEstimate)
        self.afterTokensEstimate = max(0, afterTokensEstimate)
        self.messagesCompacted = max(0, messagesCompacted)
        self.compactedUpToMessageID = compactedUpToMessageID
        self.compactedAt = compactedAt
        self.summarizerModel = summarizerModel
        self.usedLLMSummary = usedLLMSummary
        self.focusInstructions = focusInstructions
    }
}

/// Hermes-style 3-stage multi-turn session compactor:
/// 1. Zero-cost early tool output pruning (preserving valid tool_call/tool_result pairs).
/// 2. Head + Tail protection (never splitting a tool_call/tool_result exchange group).
/// 3. Structured rolling LLM checkpoint synthesis (using `thinkingEffort: .off`) with deterministic fallback.
public struct SessionCompactor: Sendable {
    public static let checkpointMarker = "[Session Context Checkpoint]"

    public static let requiredHeadings: [String] = [
        "## Goal",
        "## Constraints & Preferences",
        "## Progress",
        "### Done",
        "### In Progress",
        "## Key Decisions & Open Issues",
        "## Next Steps",
    ]

    public let client: LocalDirectClient

    public init(client: LocalDirectClient = LocalDirectClient()) {
        self.client = client
    }

    // MARK: - `/compact` Slash Command Parsing

    /// Parses `/compact` and `/compact <optional focus instructions>` from the composer input.
    public static func parseCompactSlashCommand(_ rawInput: String) -> (isCompact: Bool, focus: String?) {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (false, nil) }
        let lower = trimmed.lowercased()
        if lower == "/compact" {
            return (true, nil)
        }
        if lower.hasPrefix("/compact ") || lower.hasPrefix("/compact\t") || lower.hasPrefix("/compact\n") {
            let remainder = String(trimmed.dropFirst("/compact".count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (true, remainder.isEmpty ? nil : remainder)
        }
        return (false, nil)
    }

    // MARK: - Token Estimation

    public static func estimateTokens(for message: LocalChatMessage) -> Int {
        var chars = message.content.count + 16
        if let reasoning = message.reasoning {
            chars += min(reasoning.count, 1_000)
        }
        if let calls = message.toolCalls {
            for call in calls {
                chars += call.name.count + call.argumentsJSON.count + 24
            }
        }
        return max(1, chars / 4)
    }

    public static func estimateTokens(for messages: [LocalChatMessage]) -> Int {
        messages.reduce(0) { $0 + estimateTokens(for: $1) }
    }

    /// Extracts ordered unique workspace-relative file paths created, edited, or deleted in `messages`.
    /// Used during mid-run compaction so dropped middle turns still preserve a crisp record of modified files.
    public static func extractTouchedFilesSummary(from messages: [LocalChatMessage], limit: Int = 24) -> [String] {
        var touched: [String] = []
        for msg in messages {
            for call in msg.toolCalls ?? [] {
                guard call.name == "write_file" || call.name == "edit_file" || call.name == "delete_file" else {
                    continue
                }
                if let path = call.decodedArguments()["path"] as? String,
                   !path.isEmpty,
                   !touched.contains(path) {
                    touched.append(path)
                    if touched.count >= limit {
                        return touched
                    }
                }
            }
        }
        return touched
    }

    // MARK: - Stage 1: Zero-Cost Tool Output Pruning

    /// Condenses bulky early `.tool` result payloads (`> maxToolChars`) outside the protected recent tail
    /// while preserving every `tool_call` / `tool_result` pairing structurally intact.
    public static func pruneEarlyToolOutputs(
        _ messages: [LocalChatMessage],
        protectRecentMessages: Int = 6,
        maxToolChars: Int = 600
    ) -> [LocalChatMessage] {
        guard !messages.isEmpty else { return messages }
        let tailStart = safeTailStartIndex(in: messages, desiredTailCount: protectRecentMessages)
        guard tailStart > 0 else { return messages }

        var result = messages
        for idx in 0..<tailStart {
            let msg = result[idx]
            guard msg.role == .tool, msg.content.count > maxToolChars else { continue }
            let toolName = msg.toolName ?? "tool"
            let preview = msg.content
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let clippedPreview = String(preview.prefix(160))
            let prunedContent = "[Pruned earlier \(toolName) output (\(msg.content.count) chars) — preview: \(clippedPreview)…]"
            result[idx] = LocalChatMessage(
                id: msg.id,
                role: .tool,
                content: prunedContent,
                reasoning: nil,
                toolCalls: nil,
                toolCallID: msg.toolCallID,
                toolName: msg.toolName,
                authorLabel: msg.authorLabel,
                telemetry: msg.telemetry,
                createdAt: msg.createdAt
            )
        }
        return result
    }

    // MARK: - Stage 2: Head + Tail Partitioning

    public struct MessagePartition: Sendable {
        public let head: [LocalChatMessage]
        public let middle: [LocalChatMessage]
        public let tail: [LocalChatMessage]
        public let priorCheckpointSummary: String?
    }

    /// Splits messages into protected Head (leading system/instructions + extracted prior checkpoint),
    /// compressible Middle, and verbatim protected Tail (never splitting a tool_call/tool_result group).
    public static func partitionHeadMiddleTail(
        _ messages: [LocalChatMessage],
        protectRecentMessages: Int = 6,
        contextLimitTokens: Int? = nil
    ) -> MessagePartition {
        guard !messages.isEmpty else {
            return MessagePartition(head: [], middle: [], tail: [], priorCheckpointSummary: nil)
        }

        // 1. Protect leading system messages as Head.
        var headEnd = 0
        while headEnd < messages.count && messages[headEnd].role == .system {
            headEnd += 1
        }
        let head = Array(messages[0..<headEnd])
        var remaining = Array(messages[headEnd...])

        // Extract any existing rolling checkpoint message so Stage 3 merges it forward cleanly.
        var priorSummary: String?
        if let first = remaining.first,
           first.content.hasPrefix(checkpointMarker) {
            let stripped = String(first.content.dropFirst(checkpointMarker.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty {
                priorSummary = stripped
            }
            remaining.removeFirst()
        }

        guard !remaining.isEmpty else {
            return MessagePartition(head: head, middle: [], tail: [], priorCheckpointSummary: priorSummary)
        }

        // 2. Determine protected tail size (default last `protectRecentMessages`, or up to ~20% of context budget).
        var tailStart = safeTailStartIndex(in: remaining, desiredTailCount: protectRecentMessages)
        if let limit = contextLimitTokens, limit > 0 {
            let maxTailBudget = max(400, Int(Double(limit) * 0.20))
            var tailTokens = estimateTokens(for: Array(remaining[tailStart...]))
            // If the default tail is tiny compared to 20% budget, keep the desired count;
            // if the tail alone exceeds 25% of context, shrink down to at least the last 2 safe exchanges.
            if tailTokens > Int(Double(limit) * 0.25) && remaining.count > 2 {
                var candidate = remaining.count - 2
                while candidate > tailStart {
                    let safeIdx = adjustStartToPreserveToolGroup(in: remaining, proposedStart: candidate)
                    let candidateTokens = estimateTokens(for: Array(remaining[safeIdx...]))
                    if candidateTokens <= maxTailBudget || safeIdx >= remaining.count - 1 {
                        tailStart = safeIdx
                        tailTokens = candidateTokens
                        break
                    }
                    candidate += 1
                }
            }
        }

        let middle = Array(remaining[0..<tailStart])
        let tail = Array(remaining[tailStart...])

        return MessagePartition(
            head: head,
            middle: middle,
            tail: tail,
            priorCheckpointSummary: priorSummary
        )
    }

    /// Computes a safe starting index for the last `desiredTailCount` messages without ever
    /// splitting an assistant `toolCalls` turn from its subsequent `.tool` result messages.
    public static func safeTailStartIndex(in messages: [LocalChatMessage], desiredTailCount: Int) -> Int {
        guard !messages.isEmpty else { return 0 }
        let clampedCount = max(1, desiredTailCount)
        let rawStart = max(0, messages.count - clampedCount)
        return adjustStartToPreserveToolGroup(in: messages, proposedStart: rawStart)
    }

    private static func adjustStartToPreserveToolGroup(in messages: [LocalChatMessage], proposedStart: Int) -> Int {
        var idx = max(0, min(proposedStart, messages.count))
        guard idx < messages.count else { return idx }

        // If `messages[idx]` is a `.tool` message, walk backwards past all contiguous `.tool` results
        // and include the originating `.assistant` tool-calling message so the pair is never orphaned.
        while idx > 0 && messages[idx].role == .tool {
            idx -= 1
        }
        if idx > 0 && messages[idx].role == .tool {
            idx -= 1
        }
        // Double-check: if the message immediately before `idx` is an assistant turn with toolCalls
        // whose tool result sits at `idx`, include that assistant turn too.
        if idx > 0,
           messages[idx].role == .tool,
           messages[idx - 1].role == .assistant,
           !(messages[idx - 1].toolCalls ?? []).isEmpty {
            idx -= 1
        }
        return idx
    }

    // MARK: - Effective History Builder (Preserves Full UI Transcript)

    /// Builds the compacted message window `[Checkpoint + Verbatim Tail]` to send to an LLM while
    /// keeping the user's full scrollable chat transcript untouched in the UI.
    public static func buildEffectiveHistory(
        allMessages: [LocalChatMessage],
        compactedUpToMessageID: String?,
        summaryMarkdown: String?
    ) -> [LocalChatMessage] {
        guard let summary = summaryMarkdown?.trimmingCharacters(in: .whitespacesAndNewlines),
              !summary.isEmpty else {
            return allMessages
        }

        var headSystem: [LocalChatMessage] = []
        var nonSystem: [LocalChatMessage] = []
        for msg in allMessages {
            if msg.role == .system && nonSystem.isEmpty {
                headSystem.append(msg)
            } else {
                nonSystem.append(msg)
            }
        }

        let tail: [LocalChatMessage]
        if let boundaryID = compactedUpToMessageID,
           let boundaryIdx = nonSystem.firstIndex(where: { $0.id == boundaryID }) {
            let afterIdx = boundaryIdx + 1
            if afterIdx < nonSystem.count {
                let safeIdx = adjustStartToPreserveToolGroup(in: nonSystem, proposedStart: afterIdx)
                tail = Array(nonSystem[safeIdx...])
            } else {
                tail = []
            }
        } else {
            tail = nonSystem
        }

        let checkpointMessage = LocalChatMessage(
            role: .user,
            content: "\(checkpointMarker)\n\n\(summary)",
            authorLabel: "Session Checkpoint"
        )

        return headSystem + [checkpointMessage] + tail
    }

    // MARK: - Stage 3: Full 3-Stage Compaction Execution

    /// Runs full 3-stage Hermes-style compaction over `messages` using `endpoint` (with `thinkingEffort: .off`)
    /// to synthesize a rolling structured Markdown checkpoint, falling back gracefully to a deterministic
    /// structured summary if the endpoint fails, times out, or is unavailable.
    public func compact(
        messages: [LocalChatMessage],
        priorSummary: String? = nil,
        endpoint: LocalEndpointConfig?,
        protectRecentMessages: Int = 6,
        contextLimitTokens: Int? = nil,
        focusInstructions: String? = nil,
        llmTimeoutSeconds: TimeInterval = 45
    ) async -> CompactionResult {
        let beforeTokens = Self.estimateTokens(for: messages)

        // Stage 1: Zero-cost tool output pruning outside protected tail.
        let stage1 = Self.pruneEarlyToolOutputs(
            messages,
            protectRecentMessages: protectRecentMessages,
            maxToolChars: 600
        )

        // Stage 2: Head + Tail protection (only middle slice is summarized).
        let partition = Self.partitionHeadMiddleTail(
            stage1,
            protectRecentMessages: protectRecentMessages,
            contextLimitTokens: contextLimitTokens
        )

        let effectivePrior = [priorSummary, partition.priorCheckpointSummary]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })

        // If the conversation is very short (middle is empty), summarize all non-system messages except the very last user/assistant exchange.
        let sliceToCompress: [LocalChatMessage]
        let preservedTail: [LocalChatMessage]
        if !partition.middle.isEmpty {
            sliceToCompress = partition.middle
            preservedTail = partition.tail
        } else if partition.tail.count > 2 {
            let split = Self.safeTailStartIndex(in: partition.tail, desiredTailCount: 2)
            sliceToCompress = Array(partition.tail[0..<split])
            preservedTail = Array(partition.tail[split...])
        } else {
            sliceToCompress = partition.tail
            preservedTail = []
        }

        let boundaryID = sliceToCompress.last?.id
        let transcript = Self.renderTranscriptForSummarizer(sliceToCompress, maxChars: 24_000)

        var summaryText: String?
        var usedLLM = false
        let modelLabel = endpoint?.label ?? endpoint?.modelID ?? "Deterministic Fallback"

        if let endpoint, !sliceToCompress.isEmpty {
            summaryText = await synthesizeCheckpointWithLLM(
                endpoint: endpoint,
                priorSummary: effectivePrior,
                transcript: transcript,
                focusInstructions: focusInstructions,
                timeoutSeconds: llmTimeoutSeconds
            )
            if summaryText != nil {
                usedLLM = true
            }
        }

        let finalMarkdown: String
        if let llmSummary = summaryText?.trimmingCharacters(in: .whitespacesAndNewlines), !llmSummary.isEmpty {
            finalMarkdown = Self.ensureStructuredHeadings(llmSummary)
        } else {
            finalMarkdown = Self.buildDeterministicFallbackSummary(
                messages: sliceToCompress,
                priorSummary: effectivePrior,
                focusInstructions: focusInstructions
            )
            usedLLM = false
        }

        let checkpointTokens = max(1, (Self.checkpointMarker.count + finalMarkdown.count) / 4)
        let afterTokens = Self.estimateTokens(for: partition.head)
            + checkpointTokens
            + Self.estimateTokens(for: preservedTail)

        return CompactionResult(
            summaryMarkdown: finalMarkdown,
            beforeTokensEstimate: beforeTokens,
            afterTokensEstimate: afterTokens,
            messagesCompacted: sliceToCompress.count,
            compactedUpToMessageID: boundaryID,
            compactedAt: Date(),
            summarizerModel: usedLLM ? modelLabel : "Deterministic Fallback",
            usedLLMSummary: usedLLM,
            focusInstructions: focusInstructions
        )
    }

    // MARK: - Stage 3 LLM Synthesizer (thinkingEffort = .off + Timeout)

    private func synthesizeCheckpointWithLLM(
        endpoint: LocalEndpointConfig,
        priorSummary: String?,
        transcript: String,
        focusInstructions: String?,
        timeoutSeconds: TimeInterval
    ) async -> String? {
        let systemPrompt = """
        You are a precision technical session compactor for a coding agent.
        Compress the conversation segment into a crisp, high-signal Markdown checkpoint using EXACTLY these headings:
        ## Goal
        ## Constraints & Preferences
        ## Progress
        ### Done
        ### In Progress
        ## Key Decisions & Open Issues
        ## Next Steps

        Rules:
        - Preserve exact file paths, function/symbol names, commands, test statuses, and user constraints verbatim.
        - If a Prior Checkpoint is provided, roll forward all still-relevant goals, constraints, completed files, and open issues so nothing important is lost.
        - Be concise and factual (under 500 words). Do not invent work that did not happen.
        """

        var userParts: [String] = []
        if let focus = focusInstructions?.trimmingCharacters(in: .whitespacesAndNewlines), !focus.isEmpty {
            userParts.append("FOCUS INSTRUCTIONS FROM USER:\n\(focus)")
        }
        if let prior = priorSummary, !prior.isEmpty {
            userParts.append("PRIOR CHECKPOINT (roll forward into the updated checkpoint):\n\(prior)")
        }
        userParts.append("CONVERSATION SEGMENT TO COMPACT:\n\(transcript)")
        userParts.append("Produce the updated Markdown checkpoint with the exact required headings.")

        let promptMessage = LocalChatMessage(role: .user, content: userParts.joined(separator: "\n\n"))

        let localClient = self.client
        return await withTaskGroup(of: String?.self) { group in
            group.addTask {
                let stream = await localClient.streamChat(
                    endpoint: endpoint,
                    messages: [promptMessage],
                    tools: [],
                    temperature: 0.1,
                    maxTokens: 1_536,
                    systemPrompt: systemPrompt,
                    thinkingEffort: .off
                )
                var collected = ""
                do {
                    for try await event in stream {
                        if Task.isCancelled { return nil }
                        switch event {
                        case .textDelta(let delta):
                            collected += delta
                        case .error:
                            return nil
                        case .finished:
                            break
                        case .reasoningDelta, .toolCallDelta, .toolCallCompleted, .telemetry:
                            break
                        }
                    }
                } catch {
                    return nil
                }
                let trimmed = collected.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }

            group.addTask {
                let clamped = max(1.0, timeoutSeconds)
                try? await Task.sleep(for: .seconds(clamped))
                return nil
            }

            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    // MARK: - Transcript Formatting & Deterministic Fallback

    static func renderTranscriptForSummarizer(_ messages: [LocalChatMessage], maxChars: Int = 24_000) -> String {
        var lines: [String] = []
        var totalChars = 0

        for msg in messages {
            let roleTag: String = switch msg.role {
            case .system: "SYSTEM"
            case .user: "USER"
            case .assistant: msg.authorLabel ?? "ASSISTANT"
            case .tool: "TOOL(\(msg.toolName ?? "tool"))"
            }

            var bodyParts: [String] = []
            if let calls = msg.toolCalls, !calls.isEmpty {
                let callSummaries = calls.map { call -> String in
                    let args = call.decodedArguments()
                    if let path = args["path"] as? String {
                        return "\(call.name)(\(path))"
                    }
                    if let cmd = args["command"] as? String {
                        return "\(call.name)($ \(String(cmd.prefix(80))))"
                    }
                    return call.name
                }.joined(separator: ", ")
                bodyParts.append("[calls: \(callSummaries)]")
            }

            let trimmedContent = msg.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedContent.isEmpty {
                let limit = msg.role == .tool ? 500 : 1_600
                let clipped = trimmedContent.count > limit
                    ? String(trimmedContent.prefix(limit)) + "…"
                    : trimmedContent
                bodyParts.append(clipped)
            }

            let line = "[\(roleTag)] \(bodyParts.joined(separator: " "))"
            if totalChars + line.count > maxChars {
                lines.append("…[remaining earlier turns truncated for summarizer budget]")
                break
            }
            lines.append(line)
            totalChars += line.count + 1
        }
        return lines.joined(separator: "\n")
    }

    /// Ensures the structured checkpoint contains the standard Markdown section structure.
    public static func ensureStructuredHeadings(_ rawMarkdown: String) -> String {
        let trimmed = rawMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("## Goal") && trimmed.contains("## Progress") && trimmed.contains("## Next Steps") {
            return trimmed
        }
        return """
        ## Goal
        Continue the current coding session seamlessly.

        ## Constraints & Preferences
        Preserve workspace conventions and previously established requirements.

        ## Progress
        ### Done
        \(trimmed)

        ### In Progress
        Continuing from the recent conversation tail.

        ## Key Decisions & Open Issues
        See summary above.

        ## Next Steps
        Continue with the latest user request.
        """
    }

    /// Graceful deterministic fallback summary used when the LLM summarizer fails or times out.
    public static func buildDeterministicFallbackSummary(
        messages: [LocalChatMessage],
        priorSummary: String?,
        focusInstructions: String?
    ) -> String {
        let userGoals = messages
            .filter { $0.role == .user && !$0.content.hasPrefix(checkpointMarker) }
            .map { $0.content.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let primaryGoal = userGoals.first.map { String($0.prefix(240)) } ?? "Continue coding task in workspace."

        var touchedFiles: [String] = []
        var commandsRun: [String] = []
        for msg in messages {
            for call in msg.toolCalls ?? [] {
                let args = call.decodedArguments()
                if (call.name == "write_file" || call.name == "edit_file"),
                   let path = args["path"] as? String,
                   !touchedFiles.contains(path) {
                    touchedFiles.append(path)
                } else if call.name == "run_command",
                          let cmd = args["command"] as? String {
                    let short = String(cmd.prefix(80))
                    if !commandsRun.contains(short) {
                        commandsRun.append(short)
                    }
                }
            }
        }

        let lastAssistant = messages
            .last(where: { $0.role == .assistant && !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?
            .content
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var constraintsLines: [String] = []
        if let focus = focusInstructions?.trimmingCharacters(in: .whitespacesAndNewlines), !focus.isEmpty {
            constraintsLines.append("- Focus: \(focus)")
        }
        if let prior = priorSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !prior.isEmpty {
            let compactPrior = String(prior.prefix(600))
            constraintsLines.append("- Rolled forward from prior checkpoint:\n\(compactPrior)")
        }
        if constraintsLines.isEmpty {
            constraintsLines.append("- Preserve existing codebase architecture and tests.")
        }

        var doneLines: [String] = []
        if !touchedFiles.isEmpty {
            doneLines.append("- Modified/created files: \(touchedFiles.prefix(20).joined(separator: ", "))")
        }
        if !commandsRun.isEmpty {
            doneLines.append("- Commands run: \(commandsRun.prefix(8).map { "`\($0)`" }.joined(separator: ", "))")
        }
        if doneLines.isEmpty {
            doneLines.append("- Compacted \(messages.count) earlier conversation turns.")
        }

        let inProgressLine = lastAssistant.map { "- Latest status: \(String($0.prefix(260)))" }
            ?? "- Active work continues in recent tail messages."

        let nextStepLine = userGoals.last.map { "- Address latest user objective: \(String($0.prefix(200)))" }
            ?? "- Continue implementation and verification."

        return """
        ## Goal
        \(primaryGoal)

        ## Constraints & Preferences
        \(constraintsLines.joined(separator: "\n"))

        ## Progress
        ### Done
        \(doneLines.joined(separator: "\n"))

        ### In Progress
        \(inProgressLine)

        ## Key Decisions & Open Issues
        - Deterministic fallback checkpoint generated locally (LLM summarizer unavailable or timed out).

        ## Next Steps
        \(nextStepLine)
        """
    }
}
