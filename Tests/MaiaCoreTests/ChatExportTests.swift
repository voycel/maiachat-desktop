import Foundation
import Testing
@testable import MaiaCore

struct ChatExportTests {
    // MARK: - CodeFileTypeDetector (Explicit Tags)

    @Test func detectsExplicitLanguageTagsAndHTMLTitleSlug() {
        let html = """
        <!DOCTYPE html>
        <html>
        <head><title>Security Audit Report</title></head>
        <body><h1>Findings</h1></body>
        </html>
        """
        let htmlType = CodeFileTypeDetector.detect(language: "html", code: html)
        #expect(htmlType.displayName == "HTML")
        #expect(htmlType.fileExtension == "html")
        #expect(htmlType.syntaxLanguage == "html")
        #expect(htmlType.suggestedFilename == "Security-Audit-Report.html")

        let pyType = CodeFileTypeDetector.detect(language: "py", code: "print('hi')")
        #expect(pyType.displayName == "Python")
        #expect(pyType.fileExtension == "py")
        #expect(pyType.suggestedFilename == "script.py")

        let swiftType = CodeFileTypeDetector.detect(language: "swift", code: "let x = 1")
        #expect(swiftType.displayName == "Swift")
        #expect(swiftType.fileExtension == "swift")

        let tsxType = CodeFileTypeDetector.detect(language: "tsx", code: "export default function App() { return <div/>; }")
        #expect(tsxType.displayName == "TSX")
        #expect(tsxType.fileExtension == "tsx")
        #expect(tsxType.suggestedFilename == "Component.tsx")

        let sqlType = CodeFileTypeDetector.detect(language: "postgresql", code: "SELECT 1;")
        #expect(sqlType.displayName == "SQL")
        #expect(sqlType.fileExtension == "sql")

        let zshType = CodeFileTypeDetector.detect(language: "zsh", code: "echo ok")
        #expect(zshType.displayName == "Shell")
        #expect(zshType.fileExtension == "zsh")

        let dockerType = CodeFileTypeDetector.detect(language: "dockerfile", code: "FROM alpine:3.20\nRUN echo hi")
        #expect(dockerType.displayName == "Dockerfile")
        #expect(dockerType.suggestedFilename == "Dockerfile")
    }

    // MARK: - CodeFileTypeDetector (Untagged Content Heuristics)

    @Test func detectsUntaggedCodeByContentHeuristics() {
        let html = "<!doctype html>\n<html><body><div class=\"card\">Hello</div></body></html>"
        let detectedHTML = CodeFileTypeDetector.detect(language: nil, code: html)
        #expect(detectedHTML.displayName == "HTML")
        #expect(detectedHTML.fileExtension == "html")
        #expect(detectedHTML.suggestedFilename == "index.html")

        // Even if tagged "text" or "code", HTML heuristics still recognize HTML.
        let genericTaggedHTML = CodeFileTypeDetector.detect(language: "text", code: html)
        #expect(genericTaggedHTML.fileExtension == "html")

        let svg = "<svg viewBox=\"0 0 100 100\"><circle cx=\"50\" cy=\"50\" r=\"40\"/></svg>"
        #expect(CodeFileTypeDetector.detect(language: nil, code: svg).fileExtension == "svg")

        let json = #"{"status": "ok", "findings": [1, 2, 3]}"#
        #expect(CodeFileTypeDetector.detect(language: nil, code: json).fileExtension == "json")

        let python = "#!/usr/bin/env python3\nimport os\ndef main():\n    return os.getcwd()\n"
        #expect(CodeFileTypeDetector.detect(language: nil, code: python).fileExtension == "py")

        let swift = "import SwiftUI\nstruct DemoView: View { var body: some View { Text(\"Hi\") } }"
        #expect(CodeFileTypeDetector.detect(language: nil, code: swift).fileExtension == "swift")

        let sql = "SELECT id, email FROM users WHERE active = true;"
        #expect(CodeFileTypeDetector.detect(language: nil, code: sql).fileExtension == "sql")

        let bash = "#!/bin/bash\nset -euo pipefail\necho done"
        #expect(CodeFileTypeDetector.detect(language: nil, code: bash).fileExtension == "sh")

        let css = ":root { --accent: #ff5500; }\nbody { margin: 0; }"
        #expect(CodeFileTypeDetector.detect(language: nil, code: css).fileExtension == "css")

        let plain = "Just a couple lines of notes\nwith no code syntax."
        let plainType = CodeFileTypeDetector.detect(language: nil, code: plain)
        #expect(plainType.displayName == "Text")
        #expect(plainType.fileExtension == "txt")
    }

    // MARK: - Markdown.groupedSegments (Cross-Paragraph Selection)

    @Test func groupedSegmentsMergesConsecutiveProseAcrossHeadingsParagraphsAndLists() {
        let md = """
        ## Summary
        First paragraph with details.

        Second paragraph explaining risks.

        - Finding one
        - Finding two

        > Quoted note

        ```html
        <h1>Report</h1>
        ```

        Final paragraph after code.

        | Check | Result |
        |---|---|
        | Auth | Pass |

        Closing line.
        """

        let segments = Markdown.groupedSegments(md)
        #expect(segments.count == 5)

        if case .prose(let firstProse) = segments[0] {
            #expect(firstProse.count == 6) // heading, p1, p2, bullet1, bullet2, quote
        } else {
            Issue.record("Expected segment 0 to be a unified .prose run")
        }

        if case .code(let lang, let code) = segments[1] {
            #expect(lang == "html")
            #expect(code == "<h1>Report</h1>")
        } else {
            Issue.record("Expected segment 1 to be .code")
        }

        if case .prose(let midProse) = segments[2] {
            #expect(midProse == [.paragraph("Final paragraph after code.")])
        } else {
            Issue.record("Expected segment 2 to be .prose")
        }

        if case .table(let rows) = segments[3] {
            #expect(rows.count == 2)
        } else {
            Issue.record("Expected segment 3 to be .table")
        }

        if case .prose(let closing) = segments[4] {
            #expect(closing == [.paragraph("Closing line.")])
        } else {
            Issue.record("Expected segment 4 to be .prose")
        }
    }

    // MARK: - ChatTranscriptExporter

    @Test func sanitizedBaseNameStripsUnsafePathCharacters() {
        #expect(ChatTranscriptExporter.sanitizedBaseName("Security Audit: /etc/passwd & Auth!") == "Security-Audit-etcpasswd-Auth")
        #expect(ChatTranscriptExporter.sanitizedBaseName("   ///   ", fallback: "chat") == "chat")
        #expect(ChatTranscriptExporter.suggestedFilename(from: "Audit Report", fileExtension: ".MD") == "Audit-Report.md")
    }

    @Test func lastAssistantMessageIDsReturnsChronologicalSuffixExcludingTools() {
        let messages: [LocalChatMessage] = [
            LocalChatMessage(id: "sys", role: .system, content: "system"),
            LocalChatMessage(id: "u1", role: .user, content: "Audit this repo"),
            LocalChatMessage(id: "a1", role: .assistant, content: "Step 1"),
            LocalChatMessage(id: "t1", role: .tool, content: "raw output"),
            LocalChatMessage(id: "a2", role: .assistant, content: "Step 2"),
            LocalChatMessage(id: "a3", role: .assistant, content: "Step 3"),
            LocalChatMessage(id: "a4", role: .assistant, content: "Step 4"),
            LocalChatMessage(id: "a5", role: .assistant, content: "Step 5"),
            LocalChatMessage(id: "a6", role: .assistant, content: "Final Report"),
        ]

        let lastFive = ChatTranscriptExporter.lastAssistantMessageIDs(in: messages, count: 5)
        #expect(lastFive == ["a2", "a3", "a4", "a5", "a6"])

        let lastTen = ChatTranscriptExporter.lastAssistantMessageIDs(in: messages, count: 10)
        #expect(lastTen == ["a1", "a2", "a3", "a4", "a5", "a6"])
    }

    @Test func exportLocalSessionMarkdownExcludesToolsAndHonorsReasoningFlag() {
        let messages: [LocalChatMessage] = [
            LocalChatMessage(id: "sys", role: .system, content: "Hidden system prompt"),
            LocalChatMessage(id: "u1", role: .user, content: "Audit security"),
            LocalChatMessage(
                id: "a1",
                role: .assistant,
                content: "Checking server config.",
                reasoning: "Need to verify bind host",
                toolCalls: [
                    LocalToolCall(id: "tc1", name: "read_file", argumentsJSON: "{}"),
                    LocalToolCall(id: "tc2", name: "read_file", argumentsJSON: "{}"),
                ],
                authorLabel: "oMLX · DeepSeek-1214"
            ),
            LocalChatMessage(id: "t1", role: .tool, content: "SECRET_RAW_TOOL_OUTPUT"),
            LocalChatMessage(id: "a2", role: .assistant, content: "All checks complete.", authorLabel: "oMLX · DeepSeek-1214"),
        ]

        let fixedDate = Date(timeIntervalSince1970: 1_766_880_000)
        let withoutReasoning = ChatTranscriptExporter.exportLocalSessionMarkdown(
            title: "Blighter Security Audit",
            messages: messages,
            includeReasoning: false,
            exportedAt: fixedDate
        )
        #expect(withoutReasoning.contains("# Blighter Security Audit"))
        #expect(withoutReasoning.contains("## User"))
        #expect(withoutReasoning.contains("## Assistant · oMLX · DeepSeek-1214"))
        #expect(withoutReasoning.contains("`read_file` ×2"))
        #expect(!withoutReasoning.contains("SECRET_RAW_TOOL_OUTPUT"))
        #expect(!withoutReasoning.contains("Hidden system prompt"))
        #expect(!withoutReasoning.contains("Need to verify bind host"))

        let withReasoning = ChatTranscriptExporter.exportLocalSessionMarkdown(
            title: "Blighter Security Audit",
            messages: messages,
            includeReasoning: true,
            exportedAt: fixedDate
        )
        #expect(withReasoning.contains("<summary>Reasoning</summary>"))
        #expect(withReasoning.contains("Need to verify bind host"))
    }

    @Test func exportGenericChatMarkdownFormatsCleanDocument() {
        let md = ChatTranscriptExporter.exportGenericChatMarkdown(
            title: "HTML Landing Page",
            messages: [
                (isUser: true, author: "User", content: "Make a hero page", reasoning: ""),
                (isUser: false, author: "Maia", content: "```html\n<h1>Hello</h1>\n```", reasoning: "Plan layout"),
            ],
            includeReasoning: false
        )
        #expect(md.contains("# HTML Landing Page"))
        #expect(md.contains("## User"))
        #expect(md.contains("## Maia"))
        #expect(md.contains("<h1>Hello</h1>"))
        #expect(!md.contains("Plan layout"))
    }
}
