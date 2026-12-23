import Foundation

/// Execution target for Code Studio sessions: local Mac workspace or MaiaChat Cloud server workspace.
public enum StudioExecutionTarget: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case thisMac = "This Mac"
    case maiaCloud = "MaiaChat Cloud"

    public var id: String { rawValue }
}

/// Persisted cloud project bookmark backed by a server workspace slug on MaiaChat Cloud.
public struct CloudProjectBookmark: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var workspaceSlug: String
    public var gitRepoURL: String?
    public var conversationId: String?
    public var lastTaskKey: String?
    public let createdAt: Date
    public var lastOpenedAt: Date

    public init(
        id: String = UUID().uuidString,
        name: String,
        workspaceSlug: String? = nil,
        gitRepoURL: String? = nil,
        conversationId: String? = nil,
        lastTaskKey: String? = nil,
        createdAt: Date = Date(),
        lastOpenedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.workspaceSlug = workspaceSlug.map { Self.sanitizeWorkspaceSlug(from: $0) }
            ?? Self.sanitizeWorkspaceSlug(from: name)
        self.gitRepoURL = gitRepoURL
        self.conversationId = conversationId
        self.lastTaskKey = lastTaskKey
        self.createdAt = createdAt
        self.lastOpenedAt = lastOpenedAt
    }

    /// Sanitizes an arbitrary project name into a safe server workspace slug:
    /// lowercased ASCII alphanumeric + `-`/`_`, stripped of leading/trailing dots/slashes,
    /// with path traversal sequences (`..`) removed and fallback `"cloud-project"`.
    public static func sanitizeWorkspaceSlug(from name: String) -> String {
        var s = name
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()

        // Strip any path-traversal markers and leading/trailing dots or slashes first.
        while s.contains("..") {
            s = s.replacingOccurrences(of: "..", with: "-")
        }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "./\\"))

        var out = ""
        out.reserveCapacity(s.count)
        var previousWasDash = false
        for scalar in s.unicodeScalars {
            let v = scalar.value
            let isLowerAlpha = v >= 0x61 && v <= 0x7A // a-z
            let isDigit = v >= 0x30 && v <= 0x39      // 0-9
            if isLowerAlpha || isDigit || scalar == "_" {
                out.append(Character(scalar))
                previousWasDash = false
            } else {
                if !previousWasDash {
                    out.append("-")
                    previousWasDash = true
                }
            }
        }

        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "-._/\\"))
        if out.count > 80 {
            out = String(out.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: "-._/\\"))
        }

        let hasAlphanumeric = out.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (v >= 0x61 && v <= 0x7A) || (v >= 0x30 && v <= 0x39)
        }
        guard !out.isEmpty, hasAlphanumeric else {
            return "cloud-project"
        }
        return out
    }
}

/// File metadata emitted by cloud autonomous task events (`FileInfo` in `src/lib/autonomous/types.ts`).
public struct CloudFileInfo: Codable, Hashable, Identifiable, Sendable {
    public var id: String { resolvedPath ?? path }
    public let path: String
    public let resolvedPath: String?
    public let name: String
    public let size: Int?
    public let content: String?
    public let language: String?
    public let isNew: Bool?

    public init(
        path: String,
        resolvedPath: String? = nil,
        name: String? = nil,
        size: Int? = nil,
        content: String? = nil,
        language: String? = nil,
        isNew: Bool? = nil
    ) {
        self.path = path
        self.resolvedPath = resolvedPath
        if let name, !name.isEmpty {
            self.name = name
        } else {
            self.name = (path as NSString).lastPathComponent
        }
        self.size = size
        self.content = content
        self.language = language
        self.isNew = isNew
    }

    private enum CodingKeys: String, CodingKey {
        case path
        case resolvedPath
        case name
        case size
        case content
        case language
        case isNew
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let resolvedPath = try c.decodeIfPresent(String.self, forKey: .resolvedPath)
        let path = try c.decodeIfPresent(String.self, forKey: .path) ?? resolvedPath ?? ""
        let decodedName = try c.decodeIfPresent(String.self, forKey: .name)
        self.path = path
        self.resolvedPath = resolvedPath
        self.name = (decodedName?.isEmpty == false ? decodedName : nil) ?? (path as NSString).lastPathComponent
        self.size = try c.decodeIfPresent(Int.self, forKey: .size)
        self.content = try c.decodeIfPresent(String.self, forKey: .content)
        self.language = try c.decodeIfPresent(String.self, forKey: .language)
        self.isNew = try c.decodeIfPresent(Bool.self, forKey: .isNew)
    }
}

/// Projected server autonomous task returned by `GET /api/task/autonomous` (`projectTask` in `route.ts`).
public struct CloudAutonomousTask: Decodable, Hashable, Identifiable, Sendable {
    public struct ListEnvelope: Decodable, Sendable {
        public let success: Bool?
        public let tasks: [CloudAutonomousTask]?

        public init(success: Bool? = true, tasks: [CloudAutonomousTask]? = []) {
            self.success = success
            self.tasks = tasks
        }
    }

    public struct DetailEnvelope: Decodable, Sendable {
        public let success: Bool?
        public let task: CloudAutonomousTask?

        public init(success: Bool? = true, task: CloudAutonomousTask? = nil) {
            self.success = success
            self.task = task
        }
    }

    public let id: String
    public let conversationId: String?
    public let codingSessionId: String?
    public let taskKey: String
    public let initialPrompt: String
    public let status: String
    public let currentStep: Int?
    public let maxSteps: Int?
    public let progressSummary: String?
    public let toolCallsCount: Int?
    public let modelId: String?
    public let provider: String?
    public let runtime: String?
    public let finalOutput: String?
    public let errorMessage: String?
    public let totalTokensUsed: Int?
    public let controlMode: String?
    public let pauseKind: String?
    public let startedAt: String?
    public let completedAt: String?
    public let lastActivityAt: String?
    public let createdAt: String?
    public let isRunning: Bool?

    public init(
        id: String,
        conversationId: String? = nil,
        codingSessionId: String? = nil,
        taskKey: String,
        initialPrompt: String = "",
        status: String = "pending",
        currentStep: Int? = nil,
        maxSteps: Int? = nil,
        progressSummary: String? = nil,
        toolCallsCount: Int? = nil,
        modelId: String? = nil,
        provider: String? = nil,
        runtime: String? = nil,
        finalOutput: String? = nil,
        errorMessage: String? = nil,
        totalTokensUsed: Int? = nil,
        controlMode: String? = nil,
        pauseKind: String? = nil,
        startedAt: String? = nil,
        completedAt: String? = nil,
        lastActivityAt: String? = nil,
        createdAt: String? = nil,
        isRunning: Bool? = nil
    ) {
        self.id = id
        self.conversationId = conversationId
        self.codingSessionId = codingSessionId
        self.taskKey = taskKey
        self.initialPrompt = initialPrompt
        self.status = status
        self.currentStep = currentStep
        self.maxSteps = maxSteps
        self.progressSummary = progressSummary
        self.toolCallsCount = toolCallsCount
        self.modelId = modelId
        self.provider = provider
        self.runtime = runtime
        self.finalOutput = finalOutput
        self.errorMessage = errorMessage
        self.totalTokensUsed = totalTokensUsed
        self.controlMode = controlMode
        self.pauseKind = pauseKind
        self.startedAt = startedAt
        self.completedAt = completedAt
        self.lastActivityAt = lastActivityAt
        self.createdAt = createdAt
        self.isRunning = isRunning
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case conversationId
        case codingSessionId
        case taskKey
        case initialPrompt
        case status
        case currentStep
        case maxSteps
        case progressSummary
        case toolCallsCount
        case modelId
        case provider
        case runtime
        case finalOutput
        case errorMessage
        case totalTokensUsed
        case controlMode
        case pauseKind
        case startedAt
        case completedAt
        case lastActivityAt
        case createdAt
        case isRunning
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedTaskKey = try c.decodeIfPresent(String.self, forKey: .taskKey) ?? ""
        let decodedId = try c.decodeIfPresent(String.self, forKey: .id)
        self.id = decodedId ?? (decodedTaskKey.isEmpty ? UUID().uuidString : decodedTaskKey)
        self.conversationId = try c.decodeIfPresent(String.self, forKey: .conversationId)
        self.codingSessionId = try c.decodeIfPresent(String.self, forKey: .codingSessionId)
        self.taskKey = decodedTaskKey
        self.initialPrompt = try c.decodeIfPresent(String.self, forKey: .initialPrompt) ?? ""
        self.status = try c.decodeIfPresent(String.self, forKey: .status) ?? "pending"
        self.currentStep = try c.decodeIfPresent(Int.self, forKey: .currentStep)
        self.maxSteps = try c.decodeIfPresent(Int.self, forKey: .maxSteps)
        self.progressSummary = try c.decodeIfPresent(String.self, forKey: .progressSummary)
        self.toolCallsCount = try c.decodeIfPresent(Int.self, forKey: .toolCallsCount)
        self.modelId = try c.decodeIfPresent(String.self, forKey: .modelId)
        self.provider = try c.decodeIfPresent(String.self, forKey: .provider)
        self.runtime = try c.decodeIfPresent(String.self, forKey: .runtime)
        self.finalOutput = try c.decodeIfPresent(String.self, forKey: .finalOutput)
        self.errorMessage = try c.decodeIfPresent(String.self, forKey: .errorMessage)
        self.totalTokensUsed = try c.decodeIfPresent(Int.self, forKey: .totalTokensUsed)
        self.controlMode = try c.decodeIfPresent(String.self, forKey: .controlMode)
        self.pauseKind = try c.decodeIfPresent(String.self, forKey: .pauseKind)
        self.startedAt = try c.decodeIfPresent(String.self, forKey: .startedAt)
        self.completedAt = try c.decodeIfPresent(String.self, forKey: .completedAt)
        self.lastActivityAt = try c.decodeIfPresent(String.self, forKey: .lastActivityAt)
        self.createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
        self.isRunning = try c.decodeIfPresent(Bool.self, forKey: .isRunning)
    }

    public var isActive: Bool {
        status == "running" || status == "pending" || status == "paused" || isRunning == true
    }

    public var displayTitle: String {
        let promptLine = initialPrompt
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        let candidate = promptLine
            ?? progressSummary?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? (taskKey.isEmpty ? "Cloud Task" : taskKey)
        let collapsed = candidate.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !collapsed.isEmpty else {
            return taskKey.isEmpty ? "Cloud Task" : taskKey
        }
        return collapsed.count > 72 ? String(collapsed.prefix(71)) + "…" : collapsed
    }
}

/// Request payload for `POST /api/task/autonomous` matching `startAutonomousTaskSchema`.
public struct StartCloudAutonomousTaskRequest: Hashable, Sendable {
    public var prompt: String
    public var modelId: String
    public var projectWorkspace: String?
    public var conversationId: String?
    public var runtimeMode: String
    public var maxSteps: Int
    public var handoffSummary: String?

    public init(
        prompt: String,
        modelId: String,
        projectWorkspace: String? = nil,
        conversationId: String? = nil,
        runtimeMode: String = "supervised",
        maxSteps: Int = 30,
        handoffSummary: String? = nil
    ) {
        self.prompt = prompt
        self.modelId = modelId
        self.projectWorkspace = projectWorkspace
        self.conversationId = conversationId
        self.runtimeMode = runtimeMode == "full-access" ? "full-access" : "supervised"
        self.maxSteps = min(max(maxSteps, 1), 200)
        self.handoffSummary = handoffSummary
    }

    /// Emits the exact JSON dictionary validated by `startAutonomousTaskSchema` on `/api/task/autonomous`.
    public func toRequestBody() -> [String: Any] {
        let clampedSteps = min(max(maxSteps, 1), 200)
        let resolvedRuntimeMode = runtimeMode == "full-access" ? "full-access" : "supervised"

        var body: [String: Any] = [
            "prompt": prompt,
            "modelId": modelId,
            "workspaceSource": "server",
            "runtimeMode": resolvedRuntimeMode,
            "maxSteps": clampedSteps,
        ]

        if let workspace = projectWorkspace?.trimmingCharacters(in: .whitespacesAndNewlines), !workspace.isEmpty {
            body["projectWorkspace"] = String(workspace.prefix(1024))
        }

        if let conversationId = conversationId?.trimmingCharacters(in: .whitespacesAndNewlines), !conversationId.isEmpty {
            body["conversationId"] = conversationId
        }

        var config: [String: Any] = ["toolsEnabled": true]
        if let summary = handoffSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            config["workBoard"] = ["handoffSummary": String(summary.prefix(5000))]
        }
        body["config"] = config

        return body
    }
}

/// One parsed NDJSON event streamed from `POST /api/task/autonomous`.
public struct CloudAutonomousStreamEvent: Hashable, Sendable {
    /// Strongly typed known event kinds emitted by `runAutonomousLoop`.
    public enum Kind: String, CaseIterable, Codable, Hashable, Sendable {
        case initialized = "init"
        case stepStart = "step_start"
        case textDelta = "text_delta"
        case textComplete = "text_complete"
        case toolCall = "tool_call"
        case toolResult = "tool_result"
        case fileCreated = "file_created"
        case fileModified = "file_modified"
        case fileRead = "file_read"
        case commandExecuted = "command_executed"
        case progress = "progress"
        case steerReceived = "steer_received"
        case complete = "complete"
        case error = "error"
        case aborted = "aborted"
        case timeout = "timeout"
    }

    public let type: String
    public let taskKey: String
    public let step: Int?
    public let timestamp: String?

    public let delta: String?
    public let content: String?
    public let finalOutput: String?
    public let summary: String?
    public let error: String?

    public let toolName: String?
    public let toolCallId: String?
    public let argsSummary: String?
    public let resultSummary: String?

    public let command: String?
    public let exitCode: Int?
    public let stdout: String?
    public let stderr: String?

    public let file: CloudFileInfo?
    public let filesCreated: [CloudFileInfo]
    public let filesModified: [CloudFileInfo]

    public let totalSteps: Int?
    public let totalToolCalls: Int?
    public let totalTokens: Int?
    public let maxSteps: Int?
    public let modelId: String?
    public let projectWorkspace: String?
    public let conversationId: String?
    public let steerMessage: String?

    public var kind: Kind? { Kind(rawValue: type) }

    public var isTerminal: Bool {
        type == "complete" || type == "error" || type == "aborted" || type == "timeout"
    }

    public init(
        type: String,
        taskKey: String,
        step: Int? = nil,
        timestamp: String? = nil,
        delta: String? = nil,
        content: String? = nil,
        finalOutput: String? = nil,
        summary: String? = nil,
        error: String? = nil,
        toolName: String? = nil,
        toolCallId: String? = nil,
        argsSummary: String? = nil,
        resultSummary: String? = nil,
        command: String? = nil,
        exitCode: Int? = nil,
        stdout: String? = nil,
        stderr: String? = nil,
        file: CloudFileInfo? = nil,
        filesCreated: [CloudFileInfo] = [],
        filesModified: [CloudFileInfo] = [],
        totalSteps: Int? = nil,
        totalToolCalls: Int? = nil,
        totalTokens: Int? = nil,
        maxSteps: Int? = nil,
        modelId: String? = nil,
        projectWorkspace: String? = nil,
        conversationId: String? = nil,
        steerMessage: String? = nil
    ) {
        self.type = type
        self.taskKey = taskKey
        self.step = step
        self.timestamp = timestamp
        self.delta = delta
        self.content = content
        self.finalOutput = finalOutput
        self.summary = summary
        self.error = error
        self.toolName = toolName
        self.toolCallId = toolCallId
        self.argsSummary = argsSummary
        self.resultSummary = resultSummary
        self.command = command
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.file = file
        self.filesCreated = filesCreated
        self.filesModified = filesModified
        self.totalSteps = totalSteps
        self.totalToolCalls = totalToolCalls
        self.totalTokens = totalTokens
        self.maxSteps = maxSteps
        self.modelId = modelId
        self.projectWorkspace = projectWorkspace
        self.conversationId = conversationId
        self.steerMessage = steerMessage
    }
}

/// Safe, non-throwing NDJSON line parser for `POST /api/task/autonomous` streams.
public enum CloudAutonomousStreamParser {
    /// Parses one NDJSON line emitted by `POST /api/task/autonomous`; returns `nil` for blank or malformed lines.
    public static func parseLine(_ line: String) -> CloudAutonomousStreamEvent? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let json = (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) as? [String: Any],
              let type = json["type"] as? String,
              !type.isEmpty else {
            return nil
        }

        let taskKey = (json["taskKey"] as? String) ?? ""
        let step = intValue(json["step"])
        let timestamp = json["timestamp"] as? String
        let data = json["data"] as? [String: Any] ?? [:]

        let delta = stringValue(data["delta"]) ?? stringValue(json["delta"])
        let content = stringValue(data["content"]) ?? stringValue(json["content"])
        let finalOutput = stringValue(data["finalOutput"]) ?? stringValue(json["finalOutput"])
        let summary = stringValue(data["summary"]) ?? stringValue(json["summary"])
        let error = stringValue(data["error"]) ?? stringValue(json["error"])

        let toolName = stringValue(data["toolName"]) ?? stringValue(json["toolName"])
        let toolCallId = stringValue(data["toolCallId"]) ?? stringValue(json["toolCallId"])
        let argsSummary = stringValue(data["argsSummary"]) ?? summarizeDynamic(data["args"])
        let resultSummary = stringValue(data["resultSummary"]) ?? summarizeDynamic(data["result"])

        let command = stringValue(data["command"])
        let exitCode = intValue(data["exitCode"])
        let stdout = stringValue(data["stdout"])
        let stderr = stringValue(data["stderr"])

        let file = parseFileInfo(data["file"])
        let filesCreated = parseFileInfoList(data["filesCreated"])
        let filesModified = parseFileInfoList(data["filesModified"])

        let totalSteps = intValue(data["totalSteps"])
        let totalToolCalls = intValue(data["totalToolCalls"])
        let totalTokens = intValue(data["totalTokens"])
        let maxSteps = intValue(data["maxSteps"])
        let modelId = stringValue(data["modelId"])
        let projectWorkspace = stringValue(data["projectWorkspace"])
        let conversationId = stringValue(data["conversationId"])
        let steerMessage = stringValue(data["steerMessage"])

        return CloudAutonomousStreamEvent(
            type: type,
            taskKey: taskKey,
            step: step,
            timestamp: timestamp,
            delta: delta,
            content: content,
            finalOutput: finalOutput,
            summary: summary,
            error: error,
            toolName: toolName,
            toolCallId: toolCallId,
            argsSummary: argsSummary,
            resultSummary: resultSummary,
            command: command,
            exitCode: exitCode,
            stdout: stdout,
            stderr: stderr,
            file: file,
            filesCreated: filesCreated,
            filesModified: filesModified,
            totalSteps: totalSteps,
            totalToolCalls: totalToolCalls,
            totalTokens: totalTokens,
            maxSteps: maxSteps,
            modelId: modelId,
            projectWorkspace: projectWorkspace,
            conversationId: conversationId,
            steerMessage: steerMessage
        )
    }

    private static func stringValue(_ raw: Any?) -> String? {
        raw as? String
    }

    private static func intValue(_ raw: Any?) -> Int? {
        guard let number = raw as? NSNumber else { return nil }
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        return number.intValue
    }

    private static func boolValue(_ raw: Any?) -> Bool? {
        guard let number = raw as? NSNumber else { return nil }
        guard CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }

    private static func parseFileInfo(_ raw: Any?) -> CloudFileInfo? {
        guard let dict = raw as? [String: Any] else { return nil }
        let resolvedPath = dict["resolvedPath"] as? String
        guard let path = (dict["path"] as? String) ?? resolvedPath, !path.isEmpty else {
            return nil
        }
        return CloudFileInfo(
            path: path,
            resolvedPath: resolvedPath,
            name: dict["name"] as? String,
            size: intValue(dict["size"]),
            content: dict["content"] as? String,
            language: dict["language"] as? String,
            isNew: boolValue(dict["isNew"])
        )
    }

    private static func parseFileInfoList(_ raw: Any?) -> [CloudFileInfo] {
        guard let array = raw as? [Any] else { return [] }
        return array.compactMap(parseFileInfo)
    }

    private static func summarizeDynamic(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        let rawText: String
        switch value {
        case let string as String:
            rawText = string
        case let dict as [String: Any]:
            guard !dict.isEmpty else { return nil }
            let compact = compactJSON(dict)
            if compact.count <= 240 {
                rawText = compact
            } else {
                let priorityKeys = [
                    "error", "summary", "message", "command", "path",
                    "filePath", "query", "url", "action", "title", "output", "result",
                ]
                if let match = priorityKeys.lazy.compactMap({ dict[$0] as? String }).first(where: { !$0.isEmpty }) {
                    rawText = match
                } else {
                    rawText = compact
                }
            }
        case let array as [Any]:
            guard !array.isEmpty else { return nil }
            rawText = compactJSON(array)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                rawText = number.boolValue ? "true" : "false"
            } else {
                rawText = number.stringValue
            }
        default:
            rawText = "\(value)"
        }

        let oneLine = rawText.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !oneLine.isEmpty else { return nil }
        return oneLine.count > 240 ? String(oneLine.prefix(239)) + "…" : oneLine
    }

    private static func compactJSON(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return "\(object)"
        }
        return String(decoding: data, as: UTF8.self)
    }
}
