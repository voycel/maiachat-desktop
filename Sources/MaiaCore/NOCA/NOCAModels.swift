import Foundation

/// One of NOCA's three local controller services.
public enum NOCAServiceKind: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case computer
    case browser
    case terminal

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .computer: "Computer Controller"
        case .browser: "Browser Controller"
        case .terminal: "Terminal Controller"
        }
    }

    public var shortLabel: String {
        switch self {
        case .computer: "Computer"
        case .browser: "Browser"
        case .terminal: "Terminal"
        }
    }

    public var defaultPort: Int {
        switch self {
        case .computer: 18800
        case .browser: 18801
        case .terminal: 18802
        }
    }

    public var livenessPath: String {
        switch self {
        case .computer: "/health/live"
        case .browser, .terminal: "/health"
        }
    }

    public var readinessPath: String {
        switch self {
        case .computer: "/health/ready"
        case .browser, .terminal: "/health"
        }
    }
}

/// Execution strategy passed to `noca-agent run --mode <mode>`.
public enum NOCAExecutionMode: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case sequential
    case parallel

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .sequential: "Sequential"
        case .parallel: "Parallel"
        }
    }
}

/// Model role slots supported by NOCA's `agent.toml` `[models.<role>]` schema.
public enum NOCAModelRole: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case `default` = "default"
    case planner = "planner"
    case computerUse = "computer_use"
    case browserUse = "browser_use"
    case terminalUse = "terminal_use"
    case vision = "vision"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .default: "Default"
        case .planner: "Planner"
        case .computerUse: "Computer"
        case .browserUse: "Browser"
        case .terminalUse: "Terminal"
        case .vision: "Vision"
        }
    }

    public var envPrefix: String {
        "NOCA_AGENT_MODELS__\(rawValue.uppercased())__"
    }
}

/// Persisted route reference for a NOCA model role (mirrors `ArchonRouteRef` / `SpecialistSlotConfig`).
public struct NOCAModelRouteRef: Codable, Hashable, Identifiable, Sendable {
    public let endpointID: String?
    public let provider: String
    public let modelID: String
    public let label: String

    public var id: String {
        "\(provider)|\(endpointID ?? "")|\(modelID)"
    }

    public init(endpointID: String? = nil, provider: String, modelID: String, label: String) {
        self.endpointID = endpointID
        self.provider = provider
        self.modelID = modelID
        self.label = label
    }
}

/// Configuration for running NVIDIA NOCA natively on macOS on non-colliding loopback ports.
/// Defaults use `127.0.0.1` ports `18800 / 18801 / 18802` so they never collide with `oMLX` (`8000`)
/// or MaiaChat's Local API Server (`18765`).
public struct NOCAConfig: Codable, Hashable, Sendable {
    public static let defaultHost = "127.0.0.1"
    public static let defaultComputerPort = 18800
    public static let defaultBrowserPort = 18801
    public static let defaultTerminalPort = 18802

    public var host: String
    public var computerPort: Int
    public var browserPort: Int
    public var terminalPort: Int
    public var enableBrowserController: Bool
    public var enableTerminalController: Bool
    /// When `false` (recommended default), `noca-agent` pauses before mutating actions for explicit user approval.
    public var autoApproveTools: Bool
    public var executionMode: NOCAExecutionMode
    public var maxSteps: Int
    public var requestTimeoutSeconds: Double
    public var defaultRoute: NOCAModelRouteRef?
    public var plannerRoute: NOCAModelRouteRef?
    public var computerRoute: NOCAModelRouteRef?
    public var browserRoute: NOCAModelRouteRef?
    public var visionRoute: NOCAModelRouteRef?

    public init(
        host: String = NOCAConfig.defaultHost,
        computerPort: Int = NOCAConfig.defaultComputerPort,
        browserPort: Int = NOCAConfig.defaultBrowserPort,
        terminalPort: Int = NOCAConfig.defaultTerminalPort,
        enableBrowserController: Bool = true,
        enableTerminalController: Bool = false,
        autoApproveTools: Bool = false,
        executionMode: NOCAExecutionMode = .sequential,
        maxSteps: Int = 80,
        requestTimeoutSeconds: Double = 60,
        defaultRoute: NOCAModelRouteRef? = nil,
        plannerRoute: NOCAModelRouteRef? = nil,
        computerRoute: NOCAModelRouteRef? = nil,
        browserRoute: NOCAModelRouteRef? = nil,
        visionRoute: NOCAModelRouteRef? = nil
    ) {
        self.host = host
        self.computerPort = computerPort
        self.browserPort = browserPort
        self.terminalPort = terminalPort
        self.enableBrowserController = enableBrowserController
        self.enableTerminalController = enableTerminalController
        self.autoApproveTools = autoApproveTools
        self.executionMode = executionMode
        self.maxSteps = max(1, min(400, maxSteps))
        self.requestTimeoutSeconds = max(5, min(600, requestTimeoutSeconds))
        self.defaultRoute = defaultRoute
        self.plannerRoute = plannerRoute
        self.computerRoute = computerRoute
        self.browserRoute = browserRoute
        self.visionRoute = visionRoute
    }

    public func port(for service: NOCAServiceKind) -> Int {
        switch service {
        case .computer: computerPort
        case .browser: browserPort
        case .terminal: terminalPort
        }
    }

    public func baseURL(for service: NOCAServiceKind) -> URL? {
        let normalizedHost = Self.sanitizedLoopbackHost(host) ?? Self.defaultHost
        return URL(string: "https://\(normalizedHost):\(port(for: service))")
    }

    public var enabledServices: [NOCAServiceKind] {
        var list: [NOCAServiceKind] = [.computer]
        if enableBrowserController { list.append(.browser) }
        if enableTerminalController { list.append(.terminal) }
        return list
    }

    /// Strict loopback host validation — refuses `0.0.0.0` or external hosts so controllers are never exposed to LAN.
    public static func isLoopbackHost(_ raw: String) -> Bool {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "127.0.0.1" || normalized == "localhost" || normalized == "::1"
    }

    public static func sanitizedLoopbackHost(_ raw: String) -> String? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return isLoopbackHost(normalized) ? normalized : nil
    }
}

/// Live health state of one local NOCA controller service.
public struct NOCAServiceHealth: Codable, Hashable, Identifiable, Sendable {
    public let service: NOCAServiceKind
    public let healthy: Bool
    public let ready: Bool
    public let host: String
    public let port: Int
    public let pid: Int32?
    public let detail: String
    public let checkedAt: Date

    public var id: String { service.rawValue }

    public init(
        service: NOCAServiceKind,
        healthy: Bool,
        ready: Bool = false,
        host: String,
        port: Int,
        pid: Int32? = nil,
        detail: String,
        checkedAt: Date = Date()
    ) {
        self.service = service
        self.healthy = healthy
        self.ready = ready
        self.host = host
        self.port = port
        self.pid = pid
        self.detail = detail
        self.checkedAt = checkedAt
    }
}

/// Combined installation, permission, and service status for the local NOCA runtime.
public struct NOCAClusterStatus: Equatable, Sendable {
    public let controllersInstalled: Bool
    public let agentInstalled: Bool
    public let uvAvailable: Bool
    public let opensslAvailable: Bool
    public let chromeAvailable: Bool
    public let services: [NOCAServiceHealth]
    public let permissions: MacComputerUsePermissions

    public var isFullyInstalled: Bool {
        controllersInstalled && agentInstalled
    }

    public var isComputerRunning: Bool {
        services.first(where: { $0.service == .computer })?.healthy == true
    }

    public var isBrowserRunning: Bool {
        services.first(where: { $0.service == .browser })?.healthy == true
    }

    public var isAnyRunning: Bool {
        services.contains(where: \.healthy)
    }

    public var runningCount: Int {
        services.filter(\.healthy).count
    }

    public init(
        controllersInstalled: Bool,
        agentInstalled: Bool,
        uvAvailable: Bool,
        opensslAvailable: Bool,
        chromeAvailable: Bool,
        services: [NOCAServiceHealth],
        permissions: MacComputerUsePermissions
    ) {
        self.controllersInstalled = controllersInstalled
        self.agentInstalled = agentInstalled
        self.uvAvailable = uvAvailable
        self.opensslAvailable = opensslAvailable
        self.chromeAvailable = chromeAvailable
        self.services = services
        self.permissions = permissions
    }
}

/// One desktop window or accessibility root returned by `computer_controller /accessibility/windows`.
public struct NOCAWindowRoot: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let appName: String
    public let bundleID: String?
    public let pid: Int?
    public let kind: String
    public let capabilities: [String]
    public let focused: Bool

    public init(
        id: String,
        title: String,
        appName: String,
        bundleID: String? = nil,
        pid: Int? = nil,
        kind: String = "window",
        capabilities: [String] = [],
        focused: Bool = false
    ) {
        self.id = id
        self.title = title
        self.appName = appName
        self.bundleID = bundleID
        self.pid = pid
        self.kind = kind
        self.capabilities = capabilities
        self.focused = focused
    }
}

/// Result from `computer_controller /screenshot/` (plus optional artifact bytes from `/artifacts/{id}`).
public struct NOCAScreenshotResult: Equatable, Sendable {
    public let ok: Bool
    public let stateID: String?
    public let artifactID: String?
    public let mediaType: String
    public let imageData: Data?
    public let width: Int?
    public let height: Int?
    public let message: String

    public init(
        ok: Bool,
        stateID: String? = nil,
        artifactID: String? = nil,
        mediaType: String = "image/png",
        imageData: Data? = nil,
        width: Int? = nil,
        height: Int? = nil,
        message: String
    ) {
        self.ok = ok
        self.stateID = stateID
        self.artifactID = artifactID
        self.mediaType = mediaType
        self.imageData = imageData
        self.width = width
        self.height = height
        self.message = message
    }
}

/// Structured macOS Accessibility tree observation returned by `/accessibility/snapshot`.
public struct NOCAAccessibilitySnapshot: Equatable, Sendable {
    public let ok: Bool
    public let stateID: String?
    public let rootID: String?
    public let nodeCount: Int
    public let summaryText: String
    public let rawJSON: String

    public init(
        ok: Bool,
        stateID: String? = nil,
        rootID: String? = nil,
        nodeCount: Int = 0,
        summaryText: String,
        rawJSON: String = ""
    ) {
        self.ok = ok
        self.stateID = stateID
        self.rootID = rootID
        self.nodeCount = nodeCount
        self.summaryText = summaryText
        self.rawJSON = rawJSON
    }
}

/// Structured result returned by safety-gated NOCA computer or browser actions.
public struct NOCAActionResult: Equatable, Sendable {
    public let ok: Bool
    public let message: String
    public let stateID: String?
    public let blockedBySafety: Bool
    public let requiresConfirmation: Bool
    public let confirmationReasons: [String]
    public let missingPermission: Bool
    public let elapsedMs: Double?
    public let rawJSON: String?

    public init(
        ok: Bool,
        message: String,
        stateID: String? = nil,
        blockedBySafety: Bool = false,
        requiresConfirmation: Bool = false,
        confirmationReasons: [String] = [],
        missingPermission: Bool = false,
        elapsedMs: Double? = nil,
        rawJSON: String? = nil
    ) {
        self.ok = ok
        self.message = message
        self.stateID = stateID
        self.blockedBySafety = blockedBySafety
        self.requiresConfirmation = requiresConfirmation
        self.confirmationReasons = confirmationReasons
        self.missingPermission = missingPermission
        self.elapsedMs = elapsedMs
        self.rawJSON = rawJSON
    }
}

/// Visual point target in NOCA `computer_controller` coordinate space.
public struct NOCAPointTarget: Codable, Hashable, Sendable {
    public let x: Double
    public let y: Double
    /// Coordinate space accepted by NOCA (`"desktop_px"`, `"capture_px"`, `"model_px"`, or `"display_px"`).
    public let space: String

    public init(x: Double, y: Double, space: String = "desktop_px") {
        self.x = x
        self.y = y
        self.space = space
    }
}

/// Lifecycle state of an autonomous `noca-agent` task.
public enum NOCATaskStatus: String, Codable, Hashable, Sendable {
    case queued
    case running
    case waitingApproval = "waiting_approval"
    case waitingInput = "waiting_input"
    case paused
    case succeeded
    case failed
    case stopped

    public var isTerminal: Bool {
        switch self {
        case .succeeded, .failed, .stopped: true
        default: false
        }
    }

    public var displayName: String {
        switch self {
        case .queued: "Queued"
        case .running: "Running"
        case .waitingApproval: "Waiting for approval"
        case .waitingInput: "Waiting for input"
        case .paused: "Paused"
        case .succeeded: "Completed"
        case .failed: "Failed"
        case .stopped: "Stopped"
        }
    }
}

/// Pending human approval or clarifying question emitted by `noca-agent`.
public struct NOCAPendingApproval: Codable, Hashable, Identifiable, Sendable {
    public let requestID: String
    public let taskID: String
    public let kind: String
    public let toolName: String?
    public let summary: String
    public let argumentsJSON: String?
    public let createdAt: Date

    public var id: String { requestID }

    public init(
        requestID: String,
        taskID: String,
        kind: String = "approval",
        toolName: String? = nil,
        summary: String,
        argumentsJSON: String? = nil,
        createdAt: Date = Date()
    ) {
        self.requestID = requestID
        self.taskID = taskID
        self.kind = kind
        self.toolName = toolName
        self.summary = summary
        self.argumentsJSON = argumentsJSON
        self.createdAt = createdAt
    }
}

/// One timeline event streamed from `noca-agent events` or runner lifecycle.
public struct NOCATaskEvent: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let sequence: Int
    public let kind: String
    public let stepID: String?
    public let title: String
    public let detail: String
    public let timestamp: Date
    public let isError: Bool

    public init(
        id: String = UUID().uuidString,
        sequence: Int,
        kind: String,
        stepID: String? = nil,
        title: String,
        detail: String,
        timestamp: Date = Date(),
        isError: Bool = false
    ) {
        self.id = id
        self.sequence = sequence
        self.kind = kind
        self.stepID = stepID
        self.title = title
        self.detail = detail
        self.timestamp = timestamp
        self.isError = isError
    }
}

/// Persisted summary and event timeline for one NOCA desktop task.
public struct NOCATaskRecord: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let query: String
    public let mode: NOCAExecutionMode
    public var status: NOCATaskStatus
    public let autoApproveTools: Bool
    public let modelLabel: String
    public let createdAt: Date
    public var updatedAt: Date
    public var finalAnswer: String?
    public var errorMessage: String?
    public var events: [NOCATaskEvent]
    public var pendingApproval: NOCAPendingApproval?

    public init(
        id: String,
        query: String,
        mode: NOCAExecutionMode = .sequential,
        status: NOCATaskStatus = .queued,
        autoApproveTools: Bool = false,
        modelLabel: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        finalAnswer: String? = nil,
        errorMessage: String? = nil,
        events: [NOCATaskEvent] = [],
        pendingApproval: NOCAPendingApproval? = nil
    ) {
        self.id = id
        self.query = query
        self.mode = mode
        self.status = status
        self.autoApproveTools = autoApproveTools
        self.modelLabel = modelLabel
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.finalAnswer = finalAnswer
        self.errorMessage = errorMessage
        self.events = events
        self.pendingApproval = pendingApproval
    }
}

/// Resolved OpenAI-compatible HTTP model configuration used to build NOCA `agent.toml` + secret env vars.
public struct NOCARoleEndpoint: Hashable, Sendable {
    public let role: NOCAModelRole
    public let baseURL: String
    public let modelID: String
    public let apiKey: String?
    public let reasoningEffort: String?

    public init(
        role: NOCAModelRole,
        baseURL: String,
        modelID: String,
        apiKey: String? = nil,
        reasoningEffort: String? = nil
    ) {
        self.role = role
        self.baseURL = baseURL
        self.modelID = modelID
        self.apiKey = apiKey
        self.reasoningEffort = reasoningEffort
    }
}
