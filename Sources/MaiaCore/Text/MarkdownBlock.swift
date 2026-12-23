/// A block of a reply. Inline styling (bold, links, code spans) stays in the text for SwiftUI's
/// AttributedString markdown parser.
public enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullet(String)
    case numbered(marker: String, text: String)
    case quote(String)
    case code(language: String?, text: String)
    case table([[String]])
    case rule
}
