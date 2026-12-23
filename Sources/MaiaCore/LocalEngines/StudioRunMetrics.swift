import Foundation

/// Published API token rates (USD per 1M tokens, Dec 2026) used for equivalent-cost estimation
/// when a provider or subscription CLI does not emit an exact `total_cost_usd`.
public struct StudioModelTokenRates: Codable, Hashable, Sendable {
    public let name: String
    public let inputPerMillion: Double
    public let outputPerMillion: Double
    public let cacheReadPerMillion: Double
    public let cacheCreationPerMillion: Double

    public init(
        name: String,
        inputPerMillion: Double,
        outputPerMillion: Double,
        cacheReadPerMillion: Double,
        cacheCreationPerMillion: Double
    ) {
        self.name = name
        self.inputPerMillion = inputPerMillion
        self.outputPerMillion = outputPerMillion
        self.cacheReadPerMillion = cacheReadPerMillion
        self.cacheCreationPerMillion = cacheCreationPerMillion
    }

    public func costUSD(
        promptTokens: Int,
        outputTokens: Int,
        cacheReadTokens: Int = 0,
        cacheCreationTokens: Int = 0
    ) -> Double {
        let p = max(0, Double(promptTokens)) / 1_000_000.0
        let o = max(0, Double(outputTokens)) / 1_000_000.0
        let cr = max(0, Double(cacheReadTokens)) / 1_000_000.0
        let cw = max(0, Double(cacheCreationTokens)) / 1_000_000.0
        return (p * inputPerMillion)
            + (o * outputPerMillion)
            + (cr * cacheReadPerMillion)
            + (cw * cacheCreationPerMillion)
    }
}

/// Published Dec 2026 Anthropic API pricing table for fallback cost estimation & Opus-only comparison.
public enum StudioModelPricing {
    /// Claude Opus 5.5: $4 / 1M input, $20 / 1M output, $0.20 / 1M cache read, $5 / 1M cache write.
    public static let opus55 = StudioModelTokenRates(
        name: "Claude Opus 5.5",
        inputPerMillion: 4.0,
        outputPerMillion: 20.0,
        cacheReadPerMillion: 0.20,
        cacheCreationPerMillion: 5.0
    )

    /// Claude Fable 5.2: $8 / 1M input, $40 / 1M output, $0.20 / 1M cache read, $10 / 1M cache write.
    public static let fable52 = StudioModelTokenRates(
        name: "Claude Fable 5.2",
        inputPerMillion: 8.0,
        outputPerMillion: 40.0,
        cacheReadPerMillion: 0.20,
        cacheCreationPerMillion: 10.0
    )

    /// Claude Sonnet 5.5: $3 / 1M input, $15 / 1M output, $0.30 / 1M cache read, $3.75 / 1M cache write.
    public static let sonnet55 = StudioModelTokenRates(
        name: "Claude Sonnet 5.5",
        inputPerMillion: 3.0,
        outputPerMillion: 15.0,
        cacheReadPerMillion: 0.30,
        cacheCreationPerMillion: 3.75
    )

    /// Claude Haiku 5.5: $1 / 1M input, $5 / 1M output, $0.10 / 1M cache read, $1.25 / 1M cache write.
    public static let haiku55 = StudioModelTokenRates(
        name: "Claude Haiku 5.5",
        inputPerMillion: 1.0,
        outputPerMillion: 5.0,
        cacheReadPerMillion: 0.10,
        cacheCreationPerMillion: 1.25
    )

    /// Google Gemini 4 Neon (Dec 2026 live OpenRouter/Gemini API rates): $3 / 1M input, $15 / 1M output, $0.30 / 1M cache read.
    public static let gemini4Neon = StudioModelTokenRates(
        name: "Gemini 4 Neon",
        inputPerMillion: 3.0,
        outputPerMillion: 15.0,
        cacheReadPerMillion: 0.30,
        cacheCreationPerMillion: 3.0
    )

    /// Google Gemini 4 Carbon (Dec 2026 live rates): $4 / 1M input, $20 / 1M output, $0.40 / 1M cache read.
    public static let gemini4Carbon = StudioModelTokenRates(
        name: "Gemini 4 Carbon",
        inputPerMillion: 4.0,
        outputPerMillion: 20.0,
        cacheReadPerMillion: 0.40,
        cacheCreationPerMillion: 4.0
    )

    /// Google Gemini 4 Hydrogen (Dec 2026 live rates): $1.50 / 1M input, $7.50 / 1M output, $0.15 / 1M cache read.
    public static let gemini4Hydrogen = StudioModelTokenRates(
        name: "Gemini 4 Hydrogen",
        inputPerMillion: 1.50,
        outputPerMillion: 7.50,
        cacheReadPerMillion: 0.15,
        cacheCreationPerMillion: 1.50
    )

    /// Resolves fallback API token rates from a model ID and/or display label.
    public static func rates(forModelID modelID: String?, label: String? = nil) -> StudioModelTokenRates? {
        let combined = "\(modelID ?? "") \(label ?? "")".lowercased()
        if combined.contains("gemini-4-carbon") || combined.contains("gemini 4 carbon") { return gemini4Carbon }
        if combined.contains("gemini-4-neon") || combined.contains("gemini 4 neon") { return gemini4Neon }
        if combined.contains("gemini-4-hydrogen") || combined.contains("gemini 4 hydrogen") { return gemini4Hydrogen }
        if combined.contains("fable") { return fable52 }
        if combined.contains("opus") { return opus55 }
        if combined.contains("sonnet") { return sonnet55 }
        if combined.contains("haiku") { return haiku55 }
        if combined.contains("claude") { return sonnet55 }
        return nil
    }

    /// Computes turn cost: prefers exact reported `costUSD` when provided, else `$0` for local engines,
    /// else published fallback token pricing.
    public static func estimateTurnCostUSD(
        telemetry: LocalStreamTelemetry,
        modelLabel: String,
        isLocal: Bool
    ) -> Double {
        if let reported = telemetry.costUSD, reported >= 0 {
            return reported
        }
        if isLocal {
            return 0.0
        }
        guard let rates = rates(forModelID: telemetry.modelID, label: modelLabel) else {
            return 0.0
        }
        return rates.costUSD(
            promptTokens: telemetry.promptTokens,
            outputTokens: telemetry.completionTokens,
            cacheReadTokens: telemetry.cachedTokens ?? 0,
            cacheCreationTokens: telemetry.cacheCreationTokens ?? 0
        )
    }
}

/// Role executed during a Code Studio agent turn.
public enum StudioRunRole: String, Codable, Hashable, Sendable {
    case orchestrator = "Orchestrator"
    case coder = "Coder"
    case single = "Single"
}

/// Exact file write/edit attribution captured from mutating tool calls during a Code Studio run.
public struct StudioFileAttribution: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let path: String
    public let action: String
    public let authorRole: String
    public let modelLabel: String
    public let workerID: String?
    public let timestamp: Date

    public init(
        id: String = UUID().uuidString,
        path: String,
        action: String,
        authorRole: String,
        modelLabel: String,
        workerID: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.path = path
        self.action = action
        self.authorRole = authorRole
        self.modelLabel = modelLabel
        self.workerID = workerID
        self.timestamp = timestamp
    }

    public var fileName: String {
        URL(fileURLWithPath: path).lastPathComponent
    }
}

/// Telemetry captured for a single completed assistant turn inside a Code Studio run.
public struct StudioTurnMetric: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let turnIndex: Int
    public let role: StudioRunRole
    public let modelLabel: String
    public let modelID: String
    public let engineID: EngineID?
    public let isLocal: Bool
    public let promptTokens: Int
    public let cacheReadTokens: Int
    public let cacheCreationTokens: Int
    public let outputTokens: Int
    public let decodeTokensPerSecond: Double?
    public let promptTokensPerSecond: Double?
    public let ttftMs: Double?
    public let elapsedSeconds: Double
    public let reportedCostUSD: Double?
    public let estimatedCostUSD: Double
    public let workerID: String?
    public let timestamp: Date

    public init(
        id: String = UUID().uuidString,
        turnIndex: Int,
        role: StudioRunRole,
        modelLabel: String,
        modelID: String,
        engineID: EngineID? = nil,
        isLocal: Bool,
        promptTokens: Int,
        cacheReadTokens: Int = 0,
        cacheCreationTokens: Int = 0,
        outputTokens: Int,
        decodeTokensPerSecond: Double? = nil,
        promptTokensPerSecond: Double? = nil,
        ttftMs: Double? = nil,
        elapsedSeconds: Double,
        reportedCostUSD: Double? = nil,
        estimatedCostUSD: Double,
        workerID: String? = nil,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.turnIndex = turnIndex
        self.role = role
        self.modelLabel = modelLabel
        self.modelID = modelID
        self.engineID = engineID
        self.isLocal = isLocal
        self.promptTokens = promptTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheCreationTokens = cacheCreationTokens
        self.outputTokens = outputTokens
        self.decodeTokensPerSecond = decodeTokensPerSecond
        self.promptTokensPerSecond = promptTokensPerSecond
        self.ttftMs = ttftMs
        self.elapsedSeconds = elapsedSeconds
        self.reportedCostUSD = reportedCostUSD
        self.estimatedCostUSD = estimatedCostUSD
        self.workerID = workerID
        self.timestamp = timestamp
    }
}

/// Complete per-run telemetry, cost comparison, and file-attribution ledger for Code Studio.
/// Written to `<workspace>/.maiachat-run-metrics.json` and archived into `<workspace>/.maiachat/runs/`
/// upon run completion for transparent verification and historical inspection.
public struct StudioRunMetrics: Hashable, Sendable {
    public static let ledgerFileName = ".maiachat-run-metrics.json"
    public static let runsDirectoryRelativePath = ".maiachat/runs"

    public struct OrchestratorSummary: Codable, Hashable, Sendable {
        public let turnCount: Int
        public let promptTokens: Int
        public let cacheReadTokens: Int
        public let cacheCreationTokens: Int
        public let outputTokens: Int
        public let totalTokens: Int
        public let elapsedSeconds: Double
        public let apiEquivalentCostUSD: Double
        public let usedReportedCost: Bool
    }

    public struct CoderSummary: Codable, Hashable, Sendable {
        public let turnCount: Int
        public let promptTokens: Int
        public let cacheReadTokens: Int
        public let outputTokens: Int
        public let totalTokens: Int
        public let cacheHitRate: Double?
        public let weightedDecodeTPS: Double?
        public let averageDecodeTPS: Double?
        public let peakDecodeTPS: Double?
        public let elapsedSeconds: Double
        public let isLocal: Bool
        public let actualCostUSD: Double
        public let opusEquivalentCostUSD: Double
    }

    public struct CostComparisonSummary: Codable, Hashable, Sendable {
        public let hybridAPIEquivalentCostUSD: Double
        public let opusOnlyEquivalentCostUSD: Double
        public let savedUSD: Double
        public let savedPercent: Double
        public let totalElapsedSeconds: Double
    }

    public struct AggregateSummary: Codable, Hashable, Sendable {
        public let orchestrator: OrchestratorSummary
        public let coder: CoderSummary
        public let comparison: CostComparisonSummary
        public let overallCacheHitRate: Double?
        public let filesWrittenCount: Int
        public let filesWrittenByCoder: [String]
    }

    public let runID: String
    public let startedAt: Date
    public var finishedAt: Date?
    public let executionMode: HybridExecutionMode
    public let workspacePath: String?
    public let promptPreview: String
    public let orchestratorLabel: String?
    public let orchestratorIsSubscriptionCLI: Bool
    public let coderLabel: String
    public let coderIsLocal: Bool
    public var turns: [StudioTurnMetric]
    public var fileAttributions: [StudioFileAttribution]

    public init(
        runID: String = UUID().uuidString,
        startedAt: Date = Date(),
        finishedAt: Date? = nil,
        executionMode: HybridExecutionMode,
        workspacePath: String? = nil,
        promptPreview: String = "",
        orchestratorLabel: String? = nil,
        orchestratorIsSubscriptionCLI: Bool = false,
        coderLabel: String,
        coderIsLocal: Bool,
        turns: [StudioTurnMetric] = [],
        fileAttributions: [StudioFileAttribution] = []
    ) {
        self.runID = runID
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.executionMode = executionMode
        self.workspacePath = workspacePath
        self.promptPreview = promptPreview
        self.orchestratorLabel = orchestratorLabel
        self.orchestratorIsSubscriptionCLI = orchestratorIsSubscriptionCLI
        self.coderLabel = coderLabel
        self.coderIsLocal = coderIsLocal
        self.turns = turns
        self.fileAttributions = fileAttributions
    }

    public var hasMetrics: Bool {
        !turns.isEmpty || !fileAttributions.isEmpty
    }

    public mutating func recordTurn(
        role: StudioRunRole,
        modelLabel: String,
        isLocal: Bool,
        telemetry: LocalStreamTelemetry,
        workerID: String? = nil,
        timestamp: Date = Date()
    ) {
        let cost = StudioModelPricing.estimateTurnCostUSD(
            telemetry: telemetry,
            modelLabel: modelLabel,
            isLocal: isLocal
        )
        let turn = StudioTurnMetric(
            turnIndex: turns.count + 1,
            role: role,
            modelLabel: modelLabel,
            modelID: telemetry.modelID ?? modelLabel,
            engineID: telemetry.engineID,
            isLocal: isLocal,
            promptTokens: telemetry.promptTokens,
            cacheReadTokens: telemetry.cachedTokens ?? 0,
            cacheCreationTokens: telemetry.cacheCreationTokens ?? 0,
            outputTokens: telemetry.completionTokens,
            decodeTokensPerSecond: telemetry.decodeTokensPerSecond,
            promptTokensPerSecond: telemetry.promptTokensPerSecond,
            ttftMs: telemetry.ttftMs,
            elapsedSeconds: telemetry.elapsedSeconds,
            reportedCostUSD: telemetry.costUSD,
            estimatedCostUSD: cost,
            workerID: workerID,
            timestamp: timestamp
        )
        turns.append(turn)
    }

    public mutating func recordFileAttribution(
        path: String,
        action: String,
        authorRole: String,
        modelLabel: String,
        workerID: String? = nil,
        timestamp: Date = Date()
    ) {
        let normalized = Self.normalizeAttributedPath(path, workspacePath: workspacePath)
        guard !normalized.isEmpty else { return }
        fileAttributions.append(StudioFileAttribution(
            path: normalized,
            action: action,
            authorRole: authorRole,
            modelLabel: modelLabel,
            workerID: workerID,
            timestamp: timestamp
        ))
    }

    public static func normalizeAttributedPath(_ rawPath: String, workspacePath: String?) -> String {
        var trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let ws = workspacePath?.trimmingCharacters(in: .whitespacesAndNewlines), !ws.isEmpty {
            let wsStd = URL(fileURLWithPath: ws).standardizedFileURL.path
            let pathStd = trimmed.hasPrefix("/") ? URL(fileURLWithPath: trimmed).standardizedFileURL.path : trimmed
            let prefix = wsStd.hasSuffix("/") ? wsStd : wsStd + "/"
            if pathStd.hasPrefix(prefix) {
                trimmed = String(pathStd.dropFirst(prefix.count))
            }
        }
        while trimmed.hasPrefix("./") {
            trimmed.removeFirst(2)
        }
        return trimmed
    }

    /// Unique ordered list of file paths touched by the Coder (or Single model in single mode).
    public var uniqueCoderFilePaths: [String] {
        var seen = Set<String>()
        var ordered: [String] = []
        for entry in fileAttributions where entry.authorRole != StudioRunRole.orchestrator.rawValue {
            if seen.insert(entry.path).inserted {
                ordered.append(entry.path)
            }
        }
        return ordered
    }

    /// Deduplicated file attributions (preserving first-seen order, updating latest action/author).
    public var uniqueFileAttributions: [StudioFileAttribution] {
        var indexByPath: [String: Int] = [:]
        var result: [StudioFileAttribution] = []
        for entry in fileAttributions {
            if let existingIdx = indexByPath[entry.path] {
                result[existingIdx] = entry
            } else {
                indexByPath[entry.path] = result.count
                result.append(entry)
            }
        }
        return result
    }

    /// Computes live or final aggregate totals, throughput averages, and Opus-only cost savings.
    public var summary: AggregateSummary {
        let orchTurns = turns.filter { $0.role == .orchestrator }
        let coderTurns = turns.filter { $0.role != .orchestrator }

        let orchPrompt = orchTurns.reduce(0) { $0 + $1.promptTokens }
        let orchCacheRead = orchTurns.reduce(0) { $0 + $1.cacheReadTokens }
        let orchCacheWrite = orchTurns.reduce(0) { $0 + $1.cacheCreationTokens }
        let orchOutput = orchTurns.reduce(0) { $0 + $1.outputTokens }
        let orchTotal = orchPrompt + orchCacheRead + orchCacheWrite + orchOutput
        let orchElapsed = orchTurns.reduce(0.0) { $0 + $1.elapsedSeconds }
        let orchCost = orchTurns.reduce(0.0) { $0 + $1.estimatedCostUSD }
        let orchUsedReported = !orchTurns.isEmpty && orchTurns.allSatisfy { $0.reportedCostUSD != nil }

        let coderPrompt = coderTurns.reduce(0) { $0 + $1.promptTokens }
        let coderCacheRead = coderTurns.reduce(0) { $0 + $1.cacheReadTokens }
        let coderOutput = coderTurns.reduce(0) { $0 + $1.outputTokens }
        let coderTotal = coderPrompt + coderOutput
        let coderElapsed = coderTurns.reduce(0.0) { $0 + $1.elapsedSeconds }
        let coderActualCost = coderTurns.reduce(0.0) { $0 + $1.estimatedCostUSD }
        let coderCacheHitRate: Double? = {
            guard coderCacheRead > 0 else { return nil }
            let denom = coderIsLocal ? max(coderPrompt, coderCacheRead) : (coderPrompt + coderCacheRead)
            guard denom > 0 else { return nil }
            return min(1.0, max(0.0, Double(coderCacheRead) / Double(denom)))
        }()
        let overallCacheHitRate: Double? = {
            let totalCached = orchCacheRead + coderCacheRead
            guard totalCached > 0 else { return nil }
            let orchInDenom = orchPrompt + orchCacheRead + orchCacheWrite
            let coderInDenom = coderIsLocal ? max(coderPrompt, coderCacheRead) : (coderPrompt + coderCacheRead)
            let denom = orchInDenom + coderInDenom
            guard denom > 0 else { return nil }
            return min(1.0, max(0.0, Double(totalCached) / Double(denom)))
        }()

        let tpsTurns = coderTurns.compactMap { turn -> (tps: Double, weight: Double)? in
            guard let tps = turn.decodeTokensPerSecond, tps > 0 else { return nil }
            return (tps, Double(max(0, turn.outputTokens)))
        }
        let averageTPS: Double? = tpsTurns.isEmpty
            ? nil
            : tpsTurns.reduce(0.0) { $0 + $1.tps } / Double(tpsTurns.count)
        let peakTPS: Double? = tpsTurns.map(\.tps).max()
        let weightedTPS: Double? = {
            guard !tpsTurns.isEmpty else { return nil }
            let totalWeight = tpsTurns.reduce(0.0) { $0 + $1.weight }
            if totalWeight > 0 {
                return tpsTurns.reduce(0.0) { $0 + ($1.tps * $1.weight) } / totalWeight
            }
            return averageTPS
        }()

        // What the Coder's prompt + output tokens would have cost on Claude Opus 5.5 ($4/1M in, $20/1M out).
        let coderOpusEquiv = StudioModelPricing.opus55.costUSD(
            promptTokens: coderPrompt,
            outputTokens: coderOutput
        )

        let hybridCost = orchCost + coderActualCost
        let opusOnlyEquiv = orchCost + coderOpusEquiv
        let savedUSD = max(0.0, opusOnlyEquiv - hybridCost)
        let savedPercent = opusOnlyEquiv > 0 ? (savedUSD / opusOnlyEquiv) * 100.0 : 0.0
        let totalElapsed: Double
        if executionMode == .swarm {
            let wall = (finishedAt ?? Date()).timeIntervalSince(startedAt)
            totalElapsed = max(0, wall)
        } else if let finishedAt {
            totalElapsed = max(orchElapsed + coderElapsed, finishedAt.timeIntervalSince(startedAt))
        } else {
            totalElapsed = orchElapsed + coderElapsed
        }

        let coderFiles = uniqueCoderFilePaths

        return AggregateSummary(
            orchestrator: OrchestratorSummary(
                turnCount: orchTurns.count,
                promptTokens: orchPrompt,
                cacheReadTokens: orchCacheRead,
                cacheCreationTokens: orchCacheWrite,
                outputTokens: orchOutput,
                totalTokens: orchTotal,
                elapsedSeconds: orchElapsed,
                apiEquivalentCostUSD: orchCost,
                usedReportedCost: orchUsedReported
            ),
            coder: CoderSummary(
                turnCount: coderTurns.count,
                promptTokens: coderPrompt,
                cacheReadTokens: coderCacheRead,
                outputTokens: coderOutput,
                totalTokens: coderTotal,
                cacheHitRate: coderCacheHitRate,
                weightedDecodeTPS: weightedTPS,
                averageDecodeTPS: averageTPS,
                peakDecodeTPS: peakTPS,
                elapsedSeconds: coderElapsed,
                isLocal: coderIsLocal,
                actualCostUSD: coderActualCost,
                opusEquivalentCostUSD: coderOpusEquiv
            ),
            comparison: CostComparisonSummary(
                hybridAPIEquivalentCostUSD: hybridCost,
                opusOnlyEquivalentCostUSD: opusOnlyEquiv,
                savedUSD: savedUSD,
                savedPercent: savedPercent,
                totalElapsedSeconds: totalElapsed
            ),
            overallCacheHitRate: overallCacheHitRate,
            filesWrittenCount: coderFiles.count,
            filesWrittenByCoder: coderFiles
        )
    }

    /// Writes `<workspace>/.maiachat-run-metrics.json` AND archives a timestamped snapshot into
    /// `<workspace>/.maiachat/runs/run-<ISO-timestamp>.json` atomically if `workspaceURL` is an existing directory.
    @discardableResult
    public func writeLedger(to workspaceURL: URL) throws -> URL? {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: workspaceURL.path, isDirectory: &isDir),
              isDir.boolValue else {
            return nil
        }
        let targetURL = workspaceURL.appending(path: Self.ledgerFileName)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        try data.write(to: targetURL, options: .atomic)

        // Persist historical per-run snapshot under `<workspace>/.maiachat/runs/`.
        let runsDir = workspaceURL.appending(path: Self.runsDirectoryRelativePath, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: runsDir, withIntermediateDirectories: true)
        let archiveName = Self.runArchiveFilename(startedAt: startedAt, runID: runID)
        let archiveURL = runsDir.appending(path: archiveName)
        try? data.write(to: archiveURL, options: .atomic)

        return targetURL
    }

    /// Loads persisted per-run telemetry snapshots from `<workspace>/.maiachat/runs/*.json`, sorted newest-first.
    public static func loadRunHistory(from workspaceURL: URL, limit: Int = 50) -> [StudioRunMetrics] {
        let runsDir = workspaceURL.appending(path: Self.runsDirectoryRelativePath, directoryHint: .isDirectory)
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: runsDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var loaded: [StudioRunMetrics] = []
        for url in items where url.pathExtension.lowercased() == "json" {
            if let data = try? Data(contentsOf: url),
               let record = try? decoder.decode(StudioRunMetrics.self, from: data) {
                loaded.append(record)
            }
        }
        loaded.sort { lhs, rhs in
            if lhs.startedAt != rhs.startedAt {
                return lhs.startedAt > rhs.startedAt
            }
            return lhs.runID > rhs.runID
        }
        if loaded.count > limit {
            return Array(loaded.prefix(limit))
        }
        return loaded
    }

    public static func runArchiveFilename(startedAt: Date, runID: String) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let safeTS = iso.string(from: startedAt).replacingOccurrences(of: ":", with: "-")
        let shortID = String(runID.prefix(8))
        return "run-\(safeTS)-\(shortID).json"
    }
}

extension StudioRunMetrics: Codable {
    private enum CodingKeys: String, CodingKey {
        case runID
        case startedAt
        case finishedAt
        case executionMode
        case workspacePath
        case promptPreview
        case orchestratorLabel
        case orchestratorIsSubscriptionCLI
        case coderLabel
        case coderIsLocal
        case summary
        case turns
        case fileAttributions
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.runID = try c.decodeIfPresent(String.self, forKey: .runID) ?? UUID().uuidString
        self.startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt) ?? Date()
        self.finishedAt = try c.decodeIfPresent(Date.self, forKey: .finishedAt)
        self.executionMode = try c.decodeIfPresent(HybridExecutionMode.self, forKey: .executionMode) ?? .single
        self.workspacePath = try c.decodeIfPresent(String.self, forKey: .workspacePath)
        self.promptPreview = try c.decodeIfPresent(String.self, forKey: .promptPreview) ?? ""
        self.orchestratorLabel = try c.decodeIfPresent(String.self, forKey: .orchestratorLabel)
        self.orchestratorIsSubscriptionCLI = try c.decodeIfPresent(Bool.self, forKey: .orchestratorIsSubscriptionCLI) ?? false
        self.coderLabel = try c.decodeIfPresent(String.self, forKey: .coderLabel) ?? ""
        self.coderIsLocal = try c.decodeIfPresent(Bool.self, forKey: .coderIsLocal) ?? false
        self.turns = try c.decodeIfPresent([StudioTurnMetric].self, forKey: .turns) ?? []
        self.fileAttributions = try c.decodeIfPresent([StudioFileAttribution].self, forKey: .fileAttributions) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(runID, forKey: .runID)
        try c.encode(startedAt, forKey: .startedAt)
        try c.encodeIfPresent(finishedAt, forKey: .finishedAt)
        try c.encode(executionMode, forKey: .executionMode)
        try c.encodeIfPresent(workspacePath, forKey: .workspacePath)
        try c.encode(promptPreview, forKey: .promptPreview)
        try c.encodeIfPresent(orchestratorLabel, forKey: .orchestratorLabel)
        try c.encode(orchestratorIsSubscriptionCLI, forKey: .orchestratorIsSubscriptionCLI)
        try c.encode(coderLabel, forKey: .coderLabel)
        try c.encode(coderIsLocal, forKey: .coderIsLocal)
        try c.encode(summary, forKey: .summary)
        try c.encode(turns, forKey: .turns)
        try c.encode(fileAttributions, forKey: .fileAttributions)
    }
}
