import Foundation
import Testing
@testable import MaiaChat
@testable import MaiaCore

@MainActor
struct WorkspaceStudioStoreExclusivityTests {
    private func makeIsolatedStore() -> WorkspaceStudioStore {
        let store = WorkspaceStudioStore()
        store.useIsolatedWorkspaceManager(defaultsSuiteName: "com.maiachat.tests.\(UUID().uuidString)")
        return store
    }

    @Test func handleAgentEventCompletedTransitionsNormalRunToIdleWithoutExclusivityConflict() {
        let store = makeIsolatedStore()
        let sid = "session-normal-\(UUID().uuidString)"
        store.activeSessionID = sid
        store.isRunning = true
        store.sessionRuntimes[sid] = StudioSessionRuntime(
            sessionID: sid,
            isRunning: true,
            status: .running,
            currentRole: "Coder",
            currentPhaseSummary: "Editing file",
            runStatusNotice: "Working",
            streamingText: "partial",
            streamingReasoning: "thinking"
        )

        let finalMessages = [
            LocalChatMessage(role: .user, content: "Fix bug"),
            LocalChatMessage(role: .assistant, content: "Fixed it."),
        ]
        store.handleAgentEvent(
            .completed(finalText: "Fixed it.", iterations: 1, messages: finalMessages, telemetry: nil),
            forSessionID: sid
        )

        let runtime = store.sessionRuntimes[sid]
        #expect(runtime != nil)
        #expect(runtime?.isRunning == false)
        #expect(runtime?.status == .idle)
        #expect(runtime?.messages.count == 2)
        #expect(runtime?.streamingText == "")
        #expect(runtime?.streamingReasoning == "")
        #expect(runtime?.currentRole == nil)
        #expect(runtime?.currentPhaseSummary == nil)
        #expect(runtime?.runStatusNotice == nil)

        #expect(store.isRunning == false)
        #expect(store.messages.count == 2)
        #expect(store.streamingText == "")
        #expect(store.streamingReasoning == "")
        #expect(store.currentRole == nil)
        #expect(store.currentPhaseSummary == nil)
        #expect(store.runStatusNotice == nil)
    }

    @Test func handleAgentEventCompletedPreservesPausedStatusWhenPausedNoticeExists() {
        let store = makeIsolatedStore()
        let sid = "session-paused-\(UUID().uuidString)"
        store.activeSessionID = sid
        store.isRunning = true
        store.sessionRuntimes[sid] = StudioSessionRuntime(
            sessionID: sid,
            isRunning: true,
            status: .running
        )

        store.handleAgentEvent(
            .paused(reason: .fixedTurnLimitReached, summary: "Turn limit reached", iterations: 5),
            forSessionID: sid
        )
        let finalMessages = [
            LocalChatMessage(role: .user, content: "Refactor"),
            LocalChatMessage(role: .assistant, content: "Progress so far"),
        ]
        store.handleAgentEvent(
            .completed(finalText: "Progress so far", iterations: 5, messages: finalMessages, telemetry: nil),
            forSessionID: sid
        )

        #expect(store.sessionRuntimes[sid]?.status == .paused)
        #expect(store.sessionRuntimes[sid]?.pausedRunNotice?.reason == .fixedTurnLimitReached)
        #expect(store.sessionRuntimes[sid]?.isRunning == false)
        #expect(store.isRunning == false)
    }

    @Test func handleAgentEventBackgroundLifecycleAndFailureDoNotCorruptForegroundOrCrash() {
        let store = makeIsolatedStore()
        let fgSessionID = "session-fg-\(UUID().uuidString)"
        let bgSessionID = "session-bg-\(UUID().uuidString)"
        store.activeSessionID = fgSessionID
        store.streamingText = "foreground stream"
        store.isRunning = true

        store.handleAgentEvent(
            .iterationStarted(iteration: 1, maxIterations: 10, routeLabel: "oMLX · Qwen"),
            forSessionID: bgSessionID
        )
        store.handleAgentEvent(
            .rolePhaseChanged(role: "Coder", routeLabel: "Qwen", summary: "Implementing"),
            forSessionID: bgSessionID
        )
        store.handleAgentEvent(.runNotice("Compacting"), forSessionID: bgSessionID)
        store.handleAgentEvent(.stream(.textDelta("bg partial ")), forSessionID: bgSessionID)
        store.handleAgentEvent(.stream(.reasoningDelta("bg thought")), forSessionID: bgSessionID)
        let call = LocalToolCall(id: "tc-1", name: "read_file", argumentsJSON: #"{"path":"README.md"}"#)
        store.handleAgentEvent(.toolRequested(call), forSessionID: bgSessionID)
        store.handleAgentEvent(.toolCompleted(id: "tc-1", name: "read_file", output: "ok", isError: false), forSessionID: bgSessionID)
        store.handleAgentEvent(.verificationStarted(command: "swift test"), forSessionID: bgSessionID)
        store.handleAgentEvent(.verificationCompleted(command: "swift test", exitCode: 0, output: "pass"), forSessionID: bgSessionID)
        store.handleAgentEvent(.escalated(reason: "Retried", targetLabel: "Cloud"), forSessionID: bgSessionID)
        store.handleAgentEvent(.failed("Network dropped"), forSessionID: bgSessionID)

        let bg = store.sessionRuntimes[bgSessionID]
        #expect(bg?.status == .failed)
        #expect(bg?.isRunning == false)
        #expect(bg?.error == "Network dropped")
        #expect(bg?.messages.last?.content == "bg partial ")
        #expect(bg?.messages.last?.reasoning == "bg thought")
        #expect(bg?.streamingText == "")
        #expect(bg?.streamingReasoning == "")
        #expect(bg?.activeToolSteps.first?.state == .completed)

        // Foreground session state must stay untouched by background events
        #expect(store.streamingText == "foreground stream")
        #expect(store.isRunning == true)
    }
}
