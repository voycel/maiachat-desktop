import Testing
@testable import MaiaCore

struct ChatStreamTests {
    @Test func shouldEmitTextWhenLineIsTextDelta() {
        // Arrange
        let line = #"data: {"type":"text-delta","id":"t1","delta":"Hello"}"#
        // Act
        let event = ChatStream.parse(line)
        // Assert
        #expect(event == .text("Hello"))
    }

    @Test func shouldFinishWhenLineIsDoneMarker() {
        #expect(ChatStream.parse("data: [DONE]") == .done)
    }

    @Test func shouldIgnoreLineWhenItIsNotData() {
        #expect(ChatStream.parse(": ping") == nil)
        #expect(ChatStream.parse("") == nil)
    }

    @Test func shouldSummariseToolInputWhenInputIsAnObject() {
        // Arrange
        let line = #"data: {"type":"tool-input-available","toolCallId":"c1","toolName":"web_search","input":{"query":"weather in  Warsaw","limit":3}}"#
        // Act
        let event = ChatStream.parse(line)
        // Assert
        #expect(event == .toolInput(id: "c1", name: "web_search", summary: "weather in Warsaw"))
    }

    @Test func shouldMarkToolFailedWhenOutputIsAnError() {
        let line = #"data: {"type":"tool-output-error","toolCallId":"c1","errorText":"Timed out"}"#
        #expect(ChatStream.parse(line) == .toolFinished(id: "c1", summary: "Timed out", failed: true))
    }

    @Test func shouldReadComputerStepWhenChunkHasComputer() {
        // Arrange
        let line = #"data: {"type":"data-computerStep","data":{"computer":{"id":"pc1","name":"Maia's computer"},"screenshot":{"id":"s9"},"action":"Opening bbc.co.uk"}}"#
        // Act
        let event = ChatStream.parse(line)
        // Assert
        #expect(event == .computerStep(computerId: "pc1", computerName: "Maia's computer", screenshotId: "s9", action: "Opening bbc.co.uk"))
    }

    @Test func shouldUseDefaultMessageWhenErrorChunkHasNoText() {
        #expect(ChatStream.parse(#"data: {"type":"error"}"#) == .failed("Something went wrong."))
    }

    @Test func shouldTruncateSummaryWhenTextIsLong() {
        // Arrange
        let long = String(repeating: "a", count: 200)
        // Act
        let summary = ChatStream.summarize(long)
        // Assert
        #expect(summary.count == 140)
        #expect(summary.hasSuffix("…"))
    }

    @Test func shouldTurnToolIdIntoWordsWhenLabelling() {
        #expect(ChatStream.toolLabel("web_search") == "Web search")
        #expect(ChatStream.toolLabel("run-shell") == "Run shell")
    }
}
