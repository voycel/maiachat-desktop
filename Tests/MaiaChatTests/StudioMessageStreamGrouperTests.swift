import Foundation
import Testing
@testable import MaiaChat
@testable import MaiaCore

struct StudioMessageStreamGrouperTests {
    private func makeToolTurn(
        id: String,
        content: String,
        reasoning: String? = nil,
        toolNames: [String] = ["read_file"],
        author: String = "oMLX · DeepSeek-1214"
    ) -> LocalChatMessage {
        let calls = toolNames.enumerated().map { idx, name in
            LocalToolCall(id: "\(id)-tc-\(idx)", name: name, argumentsJSON: #"{"path":"src/app.py"}"#)
        }
        return LocalChatMessage(
            id: id,
            role: .assistant,
            content: content,
            reasoning: reasoning,
            toolCalls: calls,
            authorLabel: author
        )
    }

    @Test func narratedProgressToolTurnsAreNeverCollapsedAcrossLongRuns() {
        let messages: [LocalChatMessage] = [
            LocalChatMessage(id: "u1", role: .user, content: "Run a security audit"),
            makeToolTurn(id: "a1", content: "Let me pull the Coolify deployment.", reasoning: "Check deployment config", toolNames: ["run_command"]),
            LocalChatMessage(id: "t1", role: .tool, content: "raw deployment output", toolCallID: "a1-tc-0", toolName: "run_command"),
            makeToolTurn(id: "a2", content: "Let me check the Coolify registration state and user session posture.", reasoning: "Inspect auth posture", toolNames: ["read_file"]),
            LocalChatMessage(id: "t2", role: .tool, content: "raw file contents", toolCallID: "a2-tc-0", toolName: "read_file"),
            makeToolTurn(id: "a3", content: "Let me review the app bootstrap and SSRF handling.", reasoning: "Check SSRF guards", toolNames: ["read_file", "read_file"]),
            LocalChatMessage(id: "t3", role: .tool, content: "raw bootstrap file", toolCallID: "a3-tc-0", toolName: "read_file"),
            makeToolTurn(id: "a4", content: "Let me review the server binding, static serving and security doc.", reasoning: "Check server host bind", toolNames: ["search_files"]),
            LocalChatMessage(id: "t4", role: .tool, content: "raw grep output", toolCallID: "a4-tc-0", toolName: "search_files"),
            makeToolTurn(id: "a5", content: "Let me check settings for stored credentials and dashboard protection.", reasoning: "Check secrets", toolNames: ["read_file"]),
            LocalChatMessage(id: "t5", role: .tool, content: "raw settings", toolCallID: "a5-tc-0", toolName: "read_file"),
            LocalChatMessage(id: "a6", role: .assistant, content: "Here are the 3 security findings.", authorLabel: "oMLX · DeepSeek-1214"),
        ]

        let entries = StudioMessageStreamGrouper.group(messages: messages, showReasoning: false)

        // Raw `.tool` outputs must remain hidden, while ALL 5 narrated tool turns + user + final answer remain `.single`.
        #expect(entries.count == 7)
        for entry in entries {
            if case .toolPhaseGroup = entry {
                Issue.record("Narrated progress turns must never be collapsed into a hidden toolPhaseGroup")
            }
        }
        let ids: [String] = entries.compactMap { entry in
            if case .single(let m) = entry { return m.id }
            return nil
        }
        #expect(ids == ["u1", "a1", "a2", "a3", "a4", "a5", "a6"])
    }

    @Test func silentToolOnlyTurnsCollapseWhenReasoningHiddenAndExpandWhenReasoningShown() {
        let messages: [LocalChatMessage] = [
            LocalChatMessage(id: "u1", role: .user, content: "Inspect workspace"),
            makeToolTurn(id: "s1", content: "", reasoning: "Thinking step 1", toolNames: ["list_files"]),
            makeToolTurn(id: "s2", content: "   \n ", reasoning: "Thinking step 2", toolNames: ["read_file"]),
            makeToolTurn(id: "s3", content: "", reasoning: "Thinking step 3", toolNames: ["search_files"]),
            LocalChatMessage(id: "a4", role: .assistant, content: "All done."),
        ]

        // When showReasoning is false, 3+ silent tool-only turns still collapse into 1 quiet phase group.
        let collapsedEntries = StudioMessageStreamGrouper.group(messages: messages, showReasoning: false)
        #expect(collapsedEntries.count == 3)
        if case .toolPhaseGroup(_, _, let grouped) = collapsedEntries[1] {
            #expect(grouped.map(\.id) == ["s1", "s2", "s3"])
        } else {
            Issue.record("Expected 3 consecutive silent tool-only turns to collapse when showReasoning == false")
        }

        // When showReasoning is true, reasoning-bearing turns stay visible individually.
        let expandedEntries = StudioMessageStreamGrouper.group(messages: messages, showReasoning: true)
        #expect(expandedEntries.count == 5)
        let expandedIDs: [String] = expandedEntries.compactMap { entry in
            if case .single(let m) = entry { return m.id }
            return nil
        }
        #expect(expandedIDs == ["u1", "s1", "s2", "s3", "a4"])

        // When disableGrouping is true (multi-message selection mode), silent turns stay individually selectable.
        let ungroupedEntries = StudioMessageStreamGrouper.group(
            messages: messages,
            showReasoning: false,
            disableGrouping: true
        )
        #expect(ungroupedEntries.count == 5)
        let ungroupedIDs: [String] = ungroupedEntries.compactMap { entry in
            if case .single(let m) = entry { return m.id }
            return nil
        }
        #expect(ungroupedIDs == ["u1", "s1", "s2", "s3", "a4"])
    }

    @Test func summarizeToolCallsDeduplicatesInOrderWithoutExposingArguments() {
        let calls = [
            LocalToolCall(id: "1", name: "read_file", argumentsJSON: #"{"path":"secret.env"}"#),
            LocalToolCall(id: "2", name: "run_command", argumentsJSON: #"{"command":"curl https://internal"}"#),
            LocalToolCall(id: "3", name: "read_file", argumentsJSON: #"{"path":"config.yaml"}"#),
            LocalToolCall(id: "4", name: "read_file", argumentsJSON: #"{"path":"app.py"}"#),
        ]

        let badges = StudioMessageStreamGrouper.summarizeToolCalls(calls)
        #expect(badges == [
            StudioToolCallBadge(name: "read_file", count: 3),
            StudioToolCallBadge(name: "run_command", count: 1),
        ])
        #expect(badges.map(\.label) == ["read_file ×3", "run_command"])
    }
}
