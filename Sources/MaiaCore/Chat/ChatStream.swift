import Foundation

/// Reads the server-sent events of /api/chat, the same way the Android app does.
public enum ChatStream {
    /// Parses one SSE line; nil for blank lines, comments and chunk types the app ignores.
    public static func parse(_ line: String) -> StreamEvent? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return .done }
        guard let chunk = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] else { return nil }
        let id = chunk["toolCallId"] as? String
        let data = chunk["data"] as? [String: Any]

        switch chunk["type"] as? String {
        case "text-delta":
            return (chunk["delta"] as? String).map(StreamEvent.text)
        case "reasoning-delta":
            return (chunk["delta"] as? String).map(StreamEvent.reasoning)
        case "tool-input-start":
            return id.map { .toolStarted(id: $0, name: chunk["toolName"] as? String ?? "tool") }
        case "tool-input-available":
            return id.map { .toolInput(id: $0, name: chunk["toolName"] as? String ?? "tool", summary: summarize(chunk["input"])) }
        case "tool-output-available":
            return id.map { .toolFinished(id: $0, summary: summarize(chunk["output"]), failed: false) }
        case "tool-output-error":
            return id.map { .toolFinished(id: $0, summary: chunk["errorText"] as? String ?? "Failed", failed: true) }
        case "data-agentProgress":
            guard let title = data?["title"] as? String else { return nil }
            return .progress(title: title, detail: data?["detail"] as? String)
        case "data-computerStep":
            guard let computer = data?["computer"] as? [String: Any], let computerId = computer["id"] as? String else { return nil }
            return .computerStep(
                computerId: computerId,
                computerName: computer["name"] as? String ?? "Computer",
                screenshotId: (data?["screenshot"] as? [String: Any])?["id"] as? String,
                action: data?["action"] as? String
            )
        case "message-metadata":
            return ((chunk["messageMetadata"] as? [String: Any])?["agentName"] as? String).map(StreamEvent.agent)
        case "error":
            return .failed(chunk["errorText"] as? String ?? "Something went wrong.")
        case "finish", "abort":
            return .done
        default:
            return nil
        }
    }

    /// A one-line, human-sized preview of a tool's input or output.
    public static func summarize(_ value: Any?) -> String {
        let text: String
        switch value {
        case nil, is NSNull:
            text = ""
        case let string as String:
            text = string
        case let object as [String: Any]:
            let keys = ["query", "url", "action", "title", "summary", "message", "result"]
            text = keys.lazy.compactMap { object[$0] as? String }.first ?? json(object)
        case let array as [Any]:
            text = json(array)
        case let other?:
            text = "\(other)"
        }
        let oneLine = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return oneLine.count > 140 ? String(oneLine.prefix(139)) + "…" : oneLine
    }

    /// Turns a tool id such as "web_search" into words for a card: "Web search".
    public static func toolLabel(_ name: String) -> String {
        let words = name.replacing("_", with: " ").replacing("-", with: " ").trimmingCharacters(in: .whitespaces)
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    private static func json(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
