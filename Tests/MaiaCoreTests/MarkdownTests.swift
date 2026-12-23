import Foundation
import Testing
@testable import MaiaCore

struct MarkdownTests {
    @Test func shouldSplitBlocksWhenReplyMixesKinds() {
        // Arrange
        let text = "## Plan\nFirst **this**.\nThen that.\n\n- one\n2. two\n> note\n\n```swift\nlet x = 1\n```"
        // Act
        let blocks = Markdown.blocks(text)
        // Assert
        #expect(blocks == [
            .heading(level: 2, text: "Plan"),
            .paragraph("First **this**.\nThen that."),
            .bullet("one"),
            .numbered(marker: "2", text: "two"),
            .quote("note"),
            .code(language: "swift", text: "let x = 1"),
        ])
    }

    @Test func shouldKeepGrowingCodeWhenFenceIsStillOpen() {
        #expect(Markdown.blocks("Look:\n```\nline 1\nline 2") == [.paragraph("Look:"), .code(language: nil, text: "line 1\nline 2")])
    }

    @Test func shouldBuildTableWhenLinesArePiped() {
        // Arrange
        let text = "| Name | Price |\n|---|:---:|\n| Tea | 2 |"
        // Act
        let blocks = Markdown.blocks(text)
        // Assert
        #expect(blocks == [.table([["Name", "Price"], ["Tea", "2"]])])
    }

    @Test func shouldReadRuleWhenLineIsDashes() {
        #expect(Markdown.blocks("Above\n\n---\n\nBelow") == [.paragraph("Above"), .rule, .paragraph("Below")])
    }

    @Test func shouldOpenLinkWhenItIsWebOrMail() {
        // Arrange
        let links = ["https://maiachat.com", "HTTP://example.com/a", "mailto:hi@example.com"].compactMap { URL(string: $0) }
        // Act
        let opened = links.map(Markdown.isSafeLink)
        // Assert
        #expect(opened == [true, true, true])
    }

    @Test func shouldRefuseLinkWhenItUsesFileOrAppScheme() {
        // Arrange
        let links = ["file:///etc/hosts", "x-apple.systempreferences:com.apple.preference", "javascript:alert(1)", "relative/path"]
            .compactMap { URL(string: $0) }
        // Act
        let opened = links.map(Markdown.isSafeLink)
        // Assert
        #expect(opened == [false, false, false, false])
    }
}
