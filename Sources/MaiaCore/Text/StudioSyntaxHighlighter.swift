import Foundation

/// Semantic token kind produced by `StudioSyntaxHighlighter`.
public enum StudioSyntaxTokenKind: String, Hashable, Sendable {
    case plain
    case keyword
    case string
    case comment
    case typeName
    case number
    case functionName
    case attribute
    case diffAdd
    case diffRemove
    case diffHunk
    case diffHeader
}

/// One tokenized span of source code or unified git diff text.
public struct StudioSyntaxToken: Equatable, Hashable, Sendable {
    public let text: String
    public let kind: StudioSyntaxTokenKind

    public init(text: String, kind: StudioSyntaxTokenKind) {
        self.text = text
        self.kind = kind
    }
}

/// Classification of a single line inside a unified `git diff`.
public enum StudioDiffLineKind: String, Hashable, Sendable {
    case fileHeader
    case hunkHeader
    case addition
    case deletion
    case context
}

/// Fast, pure-Swift, zero-dependency tokenizer for source code (Swift, Python, JS/TS, JSON, HTML/CSS, Shell, etc.)
/// and unified `git diff` output. Consumed by Code Studio Diff, CodeBlock, File Previews, and Appearance Previews.
public enum StudioSyntaxHighlighter {
    private static let commonKeywords: Set<String> = [
        // Swift / C-family / JS / TS / Rust / Go
        "import", "export", "from", "as", "return", "if", "else", "for", "while", "do", "switch", "case",
        "default", "break", "continue", "in", "try", "catch", "throw", "throws", "finally", "true", "false",
        "nil", "null", "undefined", "self", "Self", "super", "this", "new", "await", "async", "let", "var",
        "const", "func", "function", "class", "struct", "enum", "actor", "protocol", "interface", "type",
        "extension", "impl", "trait", "pub", "public", "private", "internal", "fileprivate", "open", "static",
        "final", "override", "mutating", "nonisolated", "guard", "defer", "where", "init", "deinit", "some",
        "any", "inout", "typealias", "package", "module", "using", "yield", "match", "ref", "mut", "unsafe",
        "extern", "crate", "use", "mod", "typeof", "instanceof", "readonly", "extends", "implements", "void",
        // Python
        "def", "with", "lambda", "pass", "raise", "except", "elif", "and", "or", "not", "is", "None", "True",
        "False", "global", "nonlocal", "assert", "del",
        // Shell
        "fi", "then", "elif", "esac", "done", "local", "echo", "exit", "set", "unset", "cd", "export",
        // SQL
        "select", "SELECT", "FROM", "WHERE", "INSERT", "INTO", "UPDATE", "DELETE", "CREATE", "TABLE",
        "JOIN", "LEFT", "RIGHT", "INNER", "ON", "GROUP", "ORDER", "BY", "LIMIT",
    ]

    private static let builtInTypes: Set<String> = [
        "String", "Int", "Int32", "Int64", "UInt", "UInt64", "Double", "Float", "CGFloat", "Bool", "Data",
        "URL", "Date", "UUID", "Array", "Dictionary", "Set", "Result", "Task", "Error", "View", "Color",
        "Font", "Binding", "State", "Observable", "MainActor", "Sendable", "Codable", "Hashable", "Equatable",
        "Identifiable", "AsyncStream", "AsyncThrowingStream", "Promise", "Record", "Map", "Option", "Vec",
        "Box", "Arc", "Mutex", "FastAPI", "BaseModel", "Request", "Response", "HTTPException", "Optional",
        "List", "Dict", "Tuple", "Any", "number", "string", "boolean", "unknown", "never", "int", "float",
        "str", "bool", "dict", "list", "tuple",
    ]

    private static let diffMetadataPrefixes: [String] = [
        "diff --git ",
        "index ",
        "--- ",
        "+++ ",
        "new file mode ",
        "deleted file mode ",
        "old mode ",
        "new mode ",
        "similarity index ",
        "rename from ",
        "rename to ",
    ]

    /// Infers canonical language identifier from a workspace file path or filename.
    public static func inferLanguage(fromPath path: String?) -> String? {
        guard let path, !path.isEmpty else { return nil }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        switch ext {
        case "swift": return "swift"
        case "ts", "tsx": return "typescript"
        case "js", "jsx", "mjs", "cjs": return "javascript"
        case "py", "pyi": return "python"
        case "rs": return "rust"
        case "go": return "go"
        case "json", "jsonc": return "json"
        case "sh", "zsh", "bash": return "shell"
        case "yml", "yaml": return "yaml"
        case "md", "markdown": return "markdown"
        case "metal", "c", "h", "cpp", "hpp", "mm", "m": return "cpp"
        case "sql": return "sql"
        case "css", "scss": return "css"
        case "html", "htm", "xml", "svg": return "html"
        case "diff", "patch": return "diff"
        default: return ext.isEmpty ? nil : ext
        }
    }

    /// Extracts the file path from a `diff --git a/foo b/foo` or `+++ b/foo` header line for language inference.
    public static func extractDiffHeaderPath(from line: String) -> String? {
        if line.hasPrefix("diff --git ") {
            let parts = line.split(separator: " ")
            if parts.count >= 4 {
                let raw = String(parts[3])
                return raw.hasPrefix("b/") ? String(raw.dropFirst(2)) : raw
            }
        } else if line.hasPrefix("+++ ") {
            let raw = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
            if raw == "/dev/null" { return nil }
            return raw.hasPrefix("b/") ? String(raw.dropFirst(2)) : raw
        }
        return nil
    }

    /// Classifies a single line of unified `git diff` output.
    public static func classifyDiffLine(_ rawLine: String) -> StudioDiffLineKind {
        if diffMetadataPrefixes.contains(where: { rawLine.hasPrefix($0) }) {
            return .fileHeader
        }
        if rawLine.hasPrefix("@@ ") || rawLine == "@@" {
            return .hunkHeader
        }
        if rawLine.hasPrefix("+") {
            return .addition
        }
        if rawLine.hasPrefix("-") {
            return .deletion
        }
        return .context
    }

    /// Tokenizes a single unified diff line, emitting semantic diff tokens (`diffHeader`, `diffHunk`,
    /// `diffAdd`, `diffRemove`) and syntax-highlighting the code payload when `language` is provided.
    public static func tokenizeDiffLine(
        _ rawLine: String,
        language: String? = nil
    ) -> [StudioSyntaxToken] {
        let kind = classifyDiffLine(rawLine)
        switch kind {
        case .fileHeader:
            return [StudioSyntaxToken(text: rawLine, kind: .diffHeader)]
        case .hunkHeader:
            return [StudioSyntaxToken(text: rawLine, kind: .diffHunk)]
        case .addition:
            let marker = StudioSyntaxToken(text: "+", kind: .diffAdd)
            let rest = String(rawLine.dropFirst())
            guard !rest.isEmpty else { return [marker] }
            if let language, !language.isEmpty {
                var inBlock = false
                let codeTokens = tokenizeLine(rest, language: language, inBlockComment: &inBlock)
                return [marker] + codeTokens
            }
            return [marker, StudioSyntaxToken(text: rest, kind: .diffAdd)]
        case .deletion:
            let marker = StudioSyntaxToken(text: "-", kind: .diffRemove)
            let rest = String(rawLine.dropFirst())
            guard !rest.isEmpty else { return [marker] }
            if let language, !language.isEmpty {
                var inBlock = false
                let codeTokens = tokenizeLine(rest, language: language, inBlockComment: &inBlock)
                return [marker] + codeTokens
            }
            return [marker, StudioSyntaxToken(text: rest, kind: .diffRemove)]
        case .context:
            if let language, !language.isEmpty {
                var inBlock = false
                return tokenizeLine(rawLine, language: language, inBlockComment: &inBlock)
            }
            return [StudioSyntaxToken(text: rawLine, kind: .plain)]
        }
    }

    /// Tokenizes an entire multi-line source string into per-line token arrays.
    /// Automatically dispatches to unified diff tokenization when `language == "diff"` or `"patch"`.
    public static func tokenize(_ code: String, language: String?) -> [[StudioSyntaxToken]] {
        let lang = normalizedLanguage(language)
        let rawLines = code.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        // Keep extremely huge outputs responsive by bypassing character tokenization beyond 32K chars.
        guard code.count <= 32_000 else {
            return rawLines.map { [StudioSyntaxToken(text: $0, kind: .plain)] }
        }

        if lang == "diff" || lang == "patch" {
            var currentLang: String?
            return rawLines.map { line in
                if let path = extractDiffHeaderPath(from: line) {
                    currentLang = inferLanguage(fromPath: path)
                }
                return tokenizeDiffLine(line, language: currentLang)
            }
        }

        var inBlockComment = false
        return rawLines.map { line in
            tokenizeLine(line, language: lang, inBlockComment: &inBlockComment)
        }
    }

    /// Tokenizes a single line of source code cleanly.
    public static func tokenizeLine(
        _ line: String,
        language: String?,
        inBlockComment: inout Bool
    ) -> [StudioSyntaxToken] {
        guard !line.isEmpty else { return [] }
        let lang = normalizedLanguage(language)
        let chars = Array(line)
        let n = chars.count
        var i = 0
        var tokens: [StudioSyntaxToken] = []
        let hashComment = usesHashComments(lang)
        let isHTML = (lang == "html" || lang == "xml" || lang == "svg")
        let isCSS = (lang == "css" || lang == "scss")
        let isJSON = (lang == "json" || lang == "jsonc")

        func emit(_ text: String, _ kind: StudioSyntaxTokenKind) {
            guard !text.isEmpty else { return }
            if let last = tokens.last, last.kind == kind {
                tokens[tokens.count - 1] = StudioSyntaxToken(text: last.text + text, kind: kind)
            } else {
                tokens.append(StudioSyntaxToken(text: text, kind: kind))
            }
        }

        while i < n {
            if inBlockComment {
                let start = i
                if isHTML {
                    while i < n {
                        if i + 2 < n && chars[i] == "-" && chars[i + 1] == "-" && chars[i + 2] == ">" {
                            i += 3
                            inBlockComment = false
                            break
                        }
                        i += 1
                    }
                } else {
                    while i < n {
                        if i + 1 < n && chars[i] == "*" && chars[i + 1] == "/" {
                            i += 2
                            inBlockComment = false
                            break
                        }
                        i += 1
                    }
                }
                emit(String(chars[start..<i]), .comment)
                continue
            }

            let c = chars[i]

            // HTML comment <!-- ... -->
            if isHTML && c == "<" && i + 3 < n && chars[i + 1] == "!" && chars[i + 2] == "-" && chars[i + 3] == "-" {
                let start = i
                i += 4
                inBlockComment = true
                while i < n {
                    if i + 2 < n && chars[i] == "-" && chars[i + 1] == "-" && chars[i + 2] == ">" {
                        i += 3
                        inBlockComment = false
                        break
                    }
                    i += 1
                }
                emit(String(chars[start..<i]), .comment)
                continue
            }

            // HTML tag names (<div, </div)
            if isHTML && c == "<" {
                let start = i
                i += 1
                if i < n && chars[i] == "/" { i += 1 }
                let tagStart = i
                while i < n && (chars[i].isLetter || chars[i].isNumber || chars[i] == "-" || chars[i] == ":") {
                    i += 1
                }
                if i > tagStart {
                    emit(String(chars[start..<tagStart]), .plain)
                    emit(String(chars[tagStart..<i]), .keyword)
                } else {
                    emit(String(chars[start..<i]), .plain)
                }
                continue
            }

            // Line comment // or # (Python/Shell/YAML) or -- (SQL)
            if c == "/" && i + 1 < n && chars[i + 1] == "/" {
                emit(String(chars[i..<n]), .comment)
                break
            }
            if hashComment && c == "#" {
                emit(String(chars[i..<n]), .comment)
                break
            }
            if lang == "sql" && c == "-" && i + 1 < n && chars[i + 1] == "-" {
                emit(String(chars[i..<n]), .comment)
                break
            }

            // Block comment /* ... */
            if c == "/" && i + 1 < n && chars[i + 1] == "*" {
                let start = i
                i += 2
                inBlockComment = true
                while i < n {
                    if i + 1 < n && chars[i] == "*" && chars[i + 1] == "/" {
                        i += 2
                        inBlockComment = false
                        break
                    }
                    i += 1
                }
                emit(String(chars[start..<i]), .comment)
                continue
            }

            // String literals "...", '...', `...`
            if c == "\"" || c == "'" || c == "`" {
                let quote = c
                let start = i
                i += 1
                while i < n {
                    if chars[i] == "\\" && i + 1 < n {
                        i += 2
                        continue
                    }
                    if chars[i] == quote {
                        i += 1
                        break
                    }
                    i += 1
                }
                let literal = String(chars[start..<i])
                // JSON keys ("key":) stand out as attributes/properties for crisp readability
                if isJSON {
                    var look = i
                    while look < n && (chars[look] == " " || chars[look] == "\t") { look += 1 }
                    if look < n && chars[look] == ":" {
                        emit(literal, .attribute)
                        continue
                    }
                }
                emit(literal, .string)
                continue
            }

            // Attributes / decorators (@MainActor, @app.get, #if) or CSS @rules
            if (c == "@" || (c == "#" && !hashComment && !isCSS)) && i + 1 < n && (chars[i + 1].isLetter || chars[i + 1] == "_") {
                let start = i
                i += 1
                while i < n && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_") {
                    i += 1
                }
                emit(String(chars[start..<i]), .attribute)
                continue
            }

            // Shell variables ($HOME, ${VAR})
            if (lang == "shell" || lang == "bash" || lang == "sh" || lang == "zsh") && c == "$" && i + 1 < n {
                let start = i
                i += 1
                if chars[i] == "{" {
                    while i < n && chars[i] != "}" { i += 1 }
                    if i < n { i += 1 }
                } else {
                    while i < n && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_") { i += 1 }
                }
                emit(String(chars[start..<i]), .attribute)
                continue
            }

            // Numeric literals (including CSS hex #181a1f when CSS)
            if isCSS && c == "#" && i + 1 < n && isHexDigit(chars[i + 1]) {
                let start = i
                i += 1
                while i < n && isHexDigit(chars[i]) { i += 1 }
                emit(String(chars[start..<i]), .number)
                continue
            }
            if c.isNumber && (i == 0 || !(chars[i - 1].isLetter || chars[i - 1] == "_")) {
                let start = i
                i += 1
                while i < n && (chars[i].isNumber || chars[i] == "." || chars[i] == "_" || chars[i] == "x" || chars[i] == "X" || isHexDigit(chars[i])) {
                    i += 1
                }
                emit(String(chars[start..<i]), .number)
                continue
            }

            // Identifier / keyword / type / function call / CSS property
            if c.isLetter || c == "_" {
                let start = i
                i += 1
                while i < n && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_" || (isCSS && chars[i] == "-")) {
                    i += 1
                }
                let word = String(chars[start..<i])

                if isCSS {
                    var look = i
                    while look < n && (chars[look] == " " || chars[look] == "\t") { look += 1 }
                    if look < n && chars[look] == ":" {
                        emit(word, .attribute)
                        continue
                    }
                }

                if commonKeywords.contains(word) {
                    emit(word, .keyword)
                } else if builtInTypes.contains(word) || isCapitalizedTypeIdentifier(word) {
                    emit(word, .typeName)
                } else if i < n && chars[i] == "(" {
                    emit(word, .functionName)
                } else {
                    emit(word, .plain)
                }
                continue
            }

            // Plain punctuation / whitespace run
            let start = i
            i += 1
            while i < n {
                let next = chars[i]
                if next.isLetter || next.isNumber || next == "_" || next == "\"" || next == "'" || next == "`"
                    || next == "/" || next == "@" || next == "#" || next == "$" || (isHTML && next == "<")
                    || (lang == "sql" && next == "-") {
                    break
                }
                i += 1
            }
            emit(String(chars[start..<i]), .plain)
        }

        return tokens
    }

    private static func normalizedLanguage(_ language: String?) -> String {
        (language ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func usesHashComments(_ lang: String) -> Bool {
        ["python", "py", "bash", "sh", "zsh", "shell", "yaml", "yml", "toml", "ruby", "rb", "makefile"].contains(lang)
    }

    private static func isHexDigit(_ ch: Character) -> Bool {
        ch.isNumber || ("a"..."f").contains(ch.lowercased())
    }

    private static func isCapitalizedTypeIdentifier(_ word: String) -> Bool {
        guard let first = word.first, first.isUppercase, word.count > 1 else { return false }
        return word.contains(where: \.isLowercase)
    }
}
