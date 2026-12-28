import Foundation

/// Detected programming / markup language metadata for saving generated code snippets as files.
public struct CodeFileType: Equatable, Hashable, Sendable {
    public let displayName: String
    public let syntaxLanguage: String?
    public let fileExtension: String
    public let suggestedFilename: String

    public init(
        displayName: String,
        syntaxLanguage: String?,
        fileExtension: String,
        suggestedFilename: String
    ) {
        self.displayName = displayName
        self.syntaxLanguage = syntaxLanguage
        self.fileExtension = fileExtension
        self.suggestedFilename = suggestedFilename
    }
}

/// Identifies the language, file extension, and sensible default filename for a generated code block
/// using its Markdown fence label first and content-based heuristics when the fence tag is missing.
public enum CodeFileTypeDetector {
    public static func detect(language: String?, code: String) -> CodeFileType {
        let rawTag = (language ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace || $0 == ":" || $0 == "{" })
            .first
            .map(String.init) ?? ""
        let lowerTag = rawTag.lowercased()

        if !lowerTag.isEmpty, let byTag = matchByTag(lowerTag, code: code) {
            return byTag
        }
        if let byContent = matchByContent(code) {
            return byContent
        }
        if !rawTag.isEmpty && lowerTag != "text" && lowerTag != "plaintext" && lowerTag != "txt" && lowerTag != "code" {
            let safeExt = rawTag.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
            let ext = safeExt.isEmpty ? "txt" : safeExt
            return CodeFileType(
                displayName: rawTag,
                syntaxLanguage: lowerTag,
                fileExtension: ext,
                suggestedFilename: "snippet.\(ext)"
            )
        }
        return CodeFileType(
            displayName: "Text",
            syntaxLanguage: nil,
            fileExtension: "txt",
            suggestedFilename: "snippet.txt"
        )
    }

    private static func matchByTag(_ tag: String, code: String) -> CodeFileType? {
        switch tag {
        case "html", "htm":
            let base = extractHTMLTitleSlug(from: code) ?? "index"
            return CodeFileType(displayName: "HTML", syntaxLanguage: "html", fileExtension: "html", suggestedFilename: "\(base).html")
        case "svg":
            return CodeFileType(displayName: "SVG", syntaxLanguage: "xml", fileExtension: "svg", suggestedFilename: "graphic.svg")
        case "xml":
            return CodeFileType(displayName: "XML", syntaxLanguage: "xml", fileExtension: "xml", suggestedFilename: "document.xml")
        case "css":
            return CodeFileType(displayName: "CSS", syntaxLanguage: "css", fileExtension: "css", suggestedFilename: "styles.css")
        case "scss", "sass":
            return CodeFileType(displayName: "SCSS", syntaxLanguage: "css", fileExtension: "scss", suggestedFilename: "styles.scss")
        case "python", "py", "py3":
            return CodeFileType(displayName: "Python", syntaxLanguage: "python", fileExtension: "py", suggestedFilename: "script.py")
        case "swift":
            return CodeFileType(displayName: "Swift", syntaxLanguage: "swift", fileExtension: "swift", suggestedFilename: "snippet.swift")
        case "javascript", "js", "mjs", "cjs":
            return CodeFileType(displayName: "JavaScript", syntaxLanguage: "javascript", fileExtension: "js", suggestedFilename: "script.js")
        case "typescript", "ts":
            return CodeFileType(displayName: "TypeScript", syntaxLanguage: "typescript", fileExtension: "ts", suggestedFilename: "script.ts")
        case "tsx":
            return CodeFileType(displayName: "TSX", syntaxLanguage: "tsx", fileExtension: "tsx", suggestedFilename: "Component.tsx")
        case "jsx":
            return CodeFileType(displayName: "JSX", syntaxLanguage: "jsx", fileExtension: "jsx", suggestedFilename: "Component.jsx")
        case "json", "jsonc", "jsonl":
            let ext = tag == "jsonl" ? "jsonl" : "json"
            return CodeFileType(displayName: "JSON", syntaxLanguage: "json", fileExtension: ext, suggestedFilename: "data.\(ext)")
        case "yaml", "yml":
            return CodeFileType(displayName: "YAML", syntaxLanguage: "yaml", fileExtension: "yaml", suggestedFilename: "config.yaml")
        case "toml":
            return CodeFileType(displayName: "TOML", syntaxLanguage: "toml", fileExtension: "toml", suggestedFilename: "config.toml")
        case "sql", "sqlite", "postgres", "postgresql", "mysql":
            return CodeFileType(displayName: "SQL", syntaxLanguage: "sql", fileExtension: "sql", suggestedFilename: "query.sql")
        case "bash", "sh", "zsh", "shell":
            let ext = tag == "zsh" ? "zsh" : "sh"
            return CodeFileType(displayName: "Shell", syntaxLanguage: "bash", fileExtension: ext, suggestedFilename: "script.\(ext)")
        case "markdown", "md":
            return CodeFileType(displayName: "Markdown", syntaxLanguage: "markdown", fileExtension: "md", suggestedFilename: "document.md")
        case "rust", "rs":
            return CodeFileType(displayName: "Rust", syntaxLanguage: "rust", fileExtension: "rs", suggestedFilename: "main.rs")
        case "go", "golang":
            return CodeFileType(displayName: "Go", syntaxLanguage: "go", fileExtension: "go", suggestedFilename: "main.go")
        case "c":
            return CodeFileType(displayName: "C", syntaxLanguage: "c", fileExtension: "c", suggestedFilename: "main.c")
        case "cpp", "c++", "cxx", "cc", "hpp":
            let ext = tag == "hpp" ? "hpp" : "cpp"
            return CodeFileType(displayName: "C++", syntaxLanguage: "cpp", fileExtension: ext, suggestedFilename: "main.\(ext)")
        case "java":
            return CodeFileType(displayName: "Java", syntaxLanguage: "java", fileExtension: "java", suggestedFilename: "Main.java")
        case "kotlin", "kt":
            return CodeFileType(displayName: "Kotlin", syntaxLanguage: "kotlin", fileExtension: "kt", suggestedFilename: "Main.kt")
        case "ruby", "rb":
            return CodeFileType(displayName: "Ruby", syntaxLanguage: "ruby", fileExtension: "rb", suggestedFilename: "script.rb")
        case "php":
            return CodeFileType(displayName: "PHP", syntaxLanguage: "php", fileExtension: "php", suggestedFilename: "index.php")
        case "dockerfile", "docker":
            return CodeFileType(displayName: "Dockerfile", syntaxLanguage: "dockerfile", fileExtension: "dockerfile", suggestedFilename: "Dockerfile")
        case "csv":
            return CodeFileType(displayName: "CSV", syntaxLanguage: nil, fileExtension: "csv", suggestedFilename: "data.csv")
        case "diff", "patch":
            return CodeFileType(displayName: "Diff", syntaxLanguage: "diff", fileExtension: "patch", suggestedFilename: "changes.patch")
        case "ini", "env", "dotenv":
            let name = tag == "ini" ? "config.ini" : ".env"
            let ext = tag == "ini" ? "ini" : "env"
            return CodeFileType(displayName: tag.uppercased(), syntaxLanguage: nil, fileExtension: ext, suggestedFilename: name)
        case "text", "plaintext", "txt", "code":
            return nil // Allow content heuristics to recognize e.g. HTML pasted in an untagged block
        default:
            return nil
        }
    }

    private static func matchByContent(_ code: String) -> CodeFileType? {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()

        // 1. HTML / SVG / XML
        if lower.hasPrefix("<!doctype html") || lower.contains("<html")
            || (lower.contains("<head") && lower.contains("<body"))
            || (lower.contains("<div") && (lower.contains("</div>") || lower.contains("<style") || lower.contains("<script"))) {
            let base = extractHTMLTitleSlug(from: trimmed) ?? "index"
            return CodeFileType(displayName: "HTML", syntaxLanguage: "html", fileExtension: "html", suggestedFilename: "\(base).html")
        }
        if lower.hasPrefix("<svg") || (lower.contains("<svg ") && lower.contains("</svg>")) {
            return CodeFileType(displayName: "SVG", syntaxLanguage: "xml", fileExtension: "svg", suggestedFilename: "graphic.svg")
        }
        if lower.hasPrefix("<?xml") {
            return CodeFileType(displayName: "XML", syntaxLanguage: "xml", fileExtension: "xml", suggestedFilename: "document.xml")
        }

        // 2. Shebangs
        let firstLine = trimmed.split(separator: "\n", maxSplits: 1).first.map(String.init)?.lowercased() ?? ""
        if firstLine.hasPrefix("#!") {
            if firstLine.contains("python") {
                return CodeFileType(displayName: "Python", syntaxLanguage: "python", fileExtension: "py", suggestedFilename: "script.py")
            }
            if firstLine.contains("zsh") {
                return CodeFileType(displayName: "Shell", syntaxLanguage: "bash", fileExtension: "zsh", suggestedFilename: "script.zsh")
            }
            if firstLine.contains("bash") || firstLine.contains("/sh") {
                return CodeFileType(displayName: "Shell", syntaxLanguage: "bash", fileExtension: "sh", suggestedFilename: "script.sh")
            }
            if firstLine.contains("node") {
                return CodeFileType(displayName: "JavaScript", syntaxLanguage: "javascript", fileExtension: "js", suggestedFilename: "script.js")
            }
        }

        // 3. Valid JSON object/array
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")) {
            if let data = trimmed.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) != nil {
                return CodeFileType(displayName: "JSON", syntaxLanguage: "json", fileExtension: "json", suggestedFilename: "data.json")
            }
        }

        // 4. Swift
        if trimmed.contains("import SwiftUI") || trimmed.contains("import Foundation")
            || trimmed.contains("struct ") && trimmed.contains(": View")
            || (trimmed.contains("func ") && trimmed.contains(" -> ") && trimmed.contains("{")) {
            return CodeFileType(displayName: "Swift", syntaxLanguage: "swift", fileExtension: "swift", suggestedFilename: "snippet.swift")
        }

        // 5. Python
        if trimmed.contains("if __name__ == \"__main__\"") || trimmed.contains("if __name__ == '__main__'")
            || (trimmed.contains("def ") && trimmed.contains("):") && (trimmed.contains("import ") || trimmed.contains("return ") || trimmed.contains("print("))) {
            return CodeFileType(displayName: "Python", syntaxLanguage: "python", fileExtension: "py", suggestedFilename: "script.py")
        }

        // 6. SQL
        if lower.hasPrefix("select ") && lower.contains(" from ")
            || lower.hasPrefix("create table ")
            || lower.hasPrefix("insert into ")
            || lower.hasPrefix("with ") && lower.contains(" select ") {
            return CodeFileType(displayName: "SQL", syntaxLanguage: "sql", fileExtension: "sql", suggestedFilename: "query.sql")
        }

        // 7. Dockerfile
        if trimmed.hasPrefix("FROM ") && (trimmed.contains("\nRUN ") || trimmed.contains("\nWORKDIR ") || trimmed.contains("\nCMD ")) {
            return CodeFileType(displayName: "Dockerfile", syntaxLanguage: "dockerfile", fileExtension: "dockerfile", suggestedFilename: "Dockerfile")
        }

        // 8. CSS
        if (trimmed.contains(":root {") || trimmed.contains("body {") || trimmed.contains("@media ")) && trimmed.contains("}") {
            return CodeFileType(displayName: "CSS", syntaxLanguage: "css", fileExtension: "css", suggestedFilename: "styles.css")
        }

        // 9. TypeScript / JavaScript
        if (trimmed.contains("interface ") && trimmed.contains("{")) || trimmed.contains(": string") || trimmed.contains(": number") {
            return CodeFileType(displayName: "TypeScript", syntaxLanguage: "typescript", fileExtension: "ts", suggestedFilename: "script.ts")
        }
        if trimmed.contains("export default ") || trimmed.contains("document.querySelector")
            || (trimmed.contains("const ") && trimmed.contains("=> {")) {
            return CodeFileType(displayName: "JavaScript", syntaxLanguage: "javascript", fileExtension: "js", suggestedFilename: "script.js")
        }

        return nil
    }

    private static func extractHTMLTitleSlug(from html: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"<title[^>]*>([^<]{1,80})</title>"#, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: html) else {
            return nil
        }
        let slug = ChatTranscriptExporter.sanitizedBaseName(String(html[range]))
        return slug.isEmpty ? nil : slug
    }
}

/// Contiguous grouping of parsed `MarkdownBlock` items so consecutive prose blocks (headings,
/// paragraphs, bullets, numbered items, quotes, rules) can render in a SINGLE selectable `Text`
/// view on macOS, enabling smooth cross-paragraph drag selection.
public enum MarkdownSegment: Equatable, Sendable {
    case prose([MarkdownBlock])
    case code(language: String?, text: String)
    case table([[String]])
}

public extension Markdown {
    static func groupedSegments(_ text: String) -> [MarkdownSegment] {
        let rawBlocks = blocks(text)
        var segments: [MarkdownSegment] = []
        var proseBuffer: [MarkdownBlock] = []

        func flushProse() {
            guard !proseBuffer.isEmpty else { return }
            segments.append(.prose(proseBuffer))
            proseBuffer = []
        }

        for block in rawBlocks {
            switch block {
            case .code(let language, let code):
                flushProse()
                segments.append(.code(language: language, text: code))
            case .table(let rows):
                flushProse()
                segments.append(.table(rows))
            case .heading, .paragraph, .bullet, .numbered, .quote, .rule:
                proseBuffer.append(block)
            }
        }
        flushProse()
        return segments
    }
}

/// Portable Markdown and plain-text exporter for full chats, selected message ranges, and single replies.
public enum ChatTranscriptExporter {
    /// Sanitizes an arbitrary chat title into a clean, cross-platform filename base (no path separators or control chars).
    public static func sanitizedBaseName(_ raw: String, fallback: String = "maiachat-export") -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        var out = ""
        var prevDash = false
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                out.unicodeScalars.append(scalar)
                prevDash = false
            } else if scalar == "-" || scalar == "_" || CharacterSet.whitespaces.contains(scalar) {
                if !out.isEmpty && !prevDash {
                    out.append("-")
                    prevDash = true
                }
            }
            if out.count >= 64 { break }
        }
        let cleaned = out.trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        return cleaned.isEmpty ? fallback : cleaned
    }

    public static func suggestedFilename(from title: String, fileExtension: String = "md", fallback: String = "maiachat-chat") -> String {
        let ext = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        let resolvedExt = ext.isEmpty ? "md" : ext
        return "\(sanitizedBaseName(title, fallback: fallback)).\(resolvedExt)"
    }

    /// Returns the IDs of the last `count` visible assistant messages in `messages` (preserving chronological order).
    public static func lastAssistantMessageIDs(in messages: [LocalChatMessage], count: Int) -> [String] {
        guard count > 0 else { return [] }
        let assistantIDs = messages
            .filter { $0.role == .assistant && isVisibleForExport($0) }
            .map(\.id)
        return Array(assistantIDs.suffix(count))
    }

    public static func isVisibleForExport(_ message: LocalChatMessage) -> Bool {
        guard message.role != .system && message.role != .tool else { return false }
        let hasText = !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasReasoning = !(message.reasoning ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasTools = !(message.toolCalls ?? []).isEmpty
        return hasText || hasReasoning || hasTools
    }

    /// Formats a single Code Studio `LocalChatMessage` for clipboard copy or file export.
    public static func exportMessageMarkdown(_ message: LocalChatMessage, includeReasoning: Bool = false) -> String {
        var sections: [String] = []
        if includeReasoning, let reasoning = message.reasoning?.trimmingCharacters(in: .whitespacesAndNewlines), !reasoning.isEmpty {
            sections.append("<details>\n<summary>Reasoning</summary>\n\n\(reasoning)\n\n</details>")
        }
        let body = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty {
            sections.append(body)
        } else if let calls = message.toolCalls, !calls.isEmpty {
            let names = calls.map(\.name).joined(separator: ", ")
            sections.append("_Tools invoked: \(names)_")
        }
        return sections.joined(separator: "\n\n")
    }

    /// Formats an entire Code Studio session (or a user-selected subset of messages) as a clean Markdown document.
    public static func exportLocalSessionMarkdown(
        title: String,
        messages: [LocalChatMessage],
        includeReasoning: Bool = false,
        exportedAt: Date = Date()
    ) -> String {
        let visible = messages.filter(isVisibleForExport)
        let headerTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "MaiaChat Conversation" : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let iso = ISO8601DateFormatter()
        var parts: [String] = [
            "# \(headerTitle)",
            "_Exported from MaiaChat · \(iso.string(from: exportedAt)) · \(visible.count) \(visible.count == 1 ? "message" : "messages")_",
        ]

        for msg in visible {
            let heading: String
            switch msg.role {
            case .user:
                if let author = msg.authorLabel, !author.isEmpty {
                    heading = "## User (\(author))"
                } else {
                    heading = "## User"
                }
            case .assistant:
                if let author = msg.authorLabel, !author.isEmpty {
                    heading = "## Assistant · \(author)"
                } else {
                    heading = "## Assistant"
                }
            default:
                heading = "## \(msg.role.rawValue.capitalized)"
            }

            var blockLines: [String] = [heading]
            if includeReasoning, let reasoning = msg.reasoning?.trimmingCharacters(in: .whitespacesAndNewlines), !reasoning.isEmpty {
                blockLines.append("<details>\n<summary>Reasoning</summary>\n\n\(reasoning)\n\n</details>")
            }
            let body = msg.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty {
                blockLines.append(body)
            }
            if let calls = msg.toolCalls, !calls.isEmpty {
                let unique = orderedToolCounts(calls).map { $0.count > 1 ? "`\($0.name)` ×\($0.count)" : "`\($0.name)`" }
                blockLines.append("_Tools: \(unique.joined(separator: ", "))_")
            }
            parts.append(blockLines.joined(separator: "\n\n"))
        }

        return parts.joined(separator: "\n\n---\n\n") + "\n"
    }

    /// Formats a generic cloud/agent chat conversation as a clean Markdown document.
    public static func exportGenericChatMarkdown(
        title: String,
        messages: [(isUser: Bool, author: String, content: String, reasoning: String)],
        includeReasoning: Bool = false,
        exportedAt: Date = Date()
    ) -> String {
        let headerTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "MaiaChat Conversation" : title.trimmingCharacters(in: .whitespacesAndNewlines)
        let iso = ISO8601DateFormatter()
        let filtered = messages.filter {
            !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || (includeReasoning && !$0.reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        var parts: [String] = [
            "# \(headerTitle)",
            "_Exported from MaiaChat · \(iso.string(from: exportedAt)) · \(filtered.count) \(filtered.count == 1 ? "message" : "messages")_",
        ]

        for msg in filtered {
            let heading = msg.isUser ? "## User" : "## \(msg.author.isEmpty ? "Assistant" : msg.author)"
            var blockLines: [String] = [heading]
            let r = msg.reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
            if includeReasoning && !r.isEmpty {
                blockLines.append("<details>\n<summary>Reasoning</summary>\n\n\(r)\n\n</details>")
            }
            let c = msg.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !c.isEmpty {
                blockLines.append(c)
            }
            parts.append(blockLines.joined(separator: "\n\n"))
        }

        return parts.joined(separator: "\n\n---\n\n") + "\n"
    }

    private static func orderedToolCounts(_ calls: [LocalToolCall]) -> [(name: String, count: Int)] {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for call in calls {
            if counts[call.name] == nil { order.append(call.name) }
            counts[call.name, default: 0] += 1
        }
        return order.map { ($0, counts[$0] ?? 1) }
    }
}
