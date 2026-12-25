import Foundation

/// Structured verdict returned by the optional small local Apple Silicon model advisor
/// when assessing whether a seemingly quiet Colab runtime is still in active user workflow.
public struct ColabIdleAdvisorVerdict: Codable, Hashable, Sendable {
    public enum Decision: String, Codable, Hashable, Sendable {
        case active
        case idle
    }

    public let decision: Decision
    public let reason: String
    public let modelLabel: String
    public let evaluatedAt: Date

    public init(
        decision: Decision,
        reason: String,
        modelLabel: String,
        evaluatedAt: Date = Date()
    ) {
        self.decision = decision
        self.reason = reason
        self.modelLabel = modelLabel
        self.evaluatedAt = evaluatedAt
    }
}

/// Deterministic idle-protection state machine that prevents accidental Google Colab Compute Unit burn.
///
/// Behavior:
/// - While active work is running (streaming chat, Code Studio turn, Media Studio render, remote GPU busy,
///   model download, or recent user activity), the watchdog stays `.monitoring`.
/// - Once idle time reaches `idleTimeoutSeconds` (minus snooze extensions), the watchdog enters `.warning`
///   with a live countdown (`warningDurationSeconds`, default 300s = 5 minutes).
/// - User clicks **Continue** -> resets activity timestamp and returns to `.monitoring`.
/// - User clicks **+30 min** -> extends snooze window and returns to `.monitoring`.
/// - If the countdown reaches `0` with no confirmation, `tick` returns `.shouldAutoDisconnect` so the
///   controller immediately tears down the tunnel and runs `colab stop` to stop CU consumption.
public struct ColabIdleWatchdog: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case inactive
        case monitoring
        case warning(startedAt: Date, deadline: Date)
        case autoDisconnected(at: Date, reason: String)
    }

    public enum TickAction: Equatable, Sendable {
        case none
        case requestLocalAdvisorCheck
        case enteredWarning(remainingSeconds: Int)
        case warningTick(remainingSeconds: Int)
        case shouldAutoDisconnect(reason: String)
    }

    public var idleTimeoutSeconds: TimeInterval
    public var warningDurationSeconds: TimeInterval
    public private(set) var phase: Phase = .inactive
    public private(set) var lastActivityAt: Date
    public private(set) var snoozeUntil: Date?
    public private(set) var lastActivityDescription: String = "Runtime started"
    public private(set) var lastAdvisorVerdict: ColabIdleAdvisorVerdict?
    public private(set) var advisorCheckedForCurrentIdlePeriod: Bool = false

    public init(
        idleTimeoutMinutes: Int = 15,
        warningDurationSeconds: Int = 300,
        now: Date = Date()
    ) {
        self.idleTimeoutSeconds = TimeInterval(max(5, idleTimeoutMinutes) * 60)
        self.warningDurationSeconds = TimeInterval(max(30, warningDurationSeconds))
        self.lastActivityAt = now
    }

    public mutating func startMonitoring(at now: Date = Date(), reason: String = "Runtime started") {
        phase = .monitoring
        lastActivityAt = now
        snoozeUntil = nil
        lastActivityDescription = reason
        lastAdvisorVerdict = nil
        advisorCheckedForCurrentIdlePeriod = false
    }

    public mutating func stopMonitoring() {
        phase = .inactive
        snoozeUntil = nil
        lastAdvisorVerdict = nil
        advisorCheckedForCurrentIdlePeriod = false
    }

    /// Refreshes activity on any Colab chat turn, render, Python run, model download, or user "Continue" click.
    public mutating func recordActivity(at now: Date = Date(), description: String) {
        lastActivityAt = now
        lastActivityDescription = description
        advisorCheckedForCurrentIdlePeriod = false
        lastAdvisorVerdict = nil
        if case .warning = phase {
            phase = .monitoring
        }
    }

    /// Explicit user click on "Continue Session" inside the 5-minute countdown overlay.
    public mutating func continueSession(at now: Date = Date()) {
        recordActivity(at: now, description: "Continued by user")
        snoozeUntil = nil
    }

    /// Explicit user click on "+30 min" snooze inside the countdown overlay.
    public mutating func snooze(minutes: Int, at now: Date = Date()) {
        let clamped = max(5, min(180, minutes))
        lastActivityAt = now
        snoozeUntil = now.addingTimeInterval(TimeInterval(clamped * 60))
        lastActivityDescription = "Snoozed for \(clamped) min"
        advisorCheckedForCurrentIdlePeriod = false
        lastAdvisorVerdict = nil
        phase = .monitoring
    }

    /// Applies a verdict from the optional small local Apple Silicon model advisor.
    public mutating func applyAdvisorVerdict(_ verdict: ColabIdleAdvisorVerdict, at now: Date = Date()) {
        lastAdvisorVerdict = verdict
        advisorCheckedForCurrentIdlePeriod = true
        if verdict.decision == .active {
            // Grant a short 5-minute grace extension while keeping monitoring active.
            snoozeUntil = max(snoozeUntil ?? now, now.addingTimeInterval(5 * 60))
            if case .warning = phase {
                phase = .monitoring
            }
        }
    }

    public func idleSeconds(at now: Date) -> TimeInterval {
        max(0, now.timeIntervalSince(lastActivityAt))
    }

    public func remainingWarningSeconds(at now: Date) -> Int? {
        guard case .warning(_, let deadline) = phase else { return nil }
        return max(0, Int(ceil(deadline.timeIntervalSince(now))))
    }

    /// Evaluates watchdog state on a periodic tick (e.g., every 1s during warning, every 5–15s while monitoring).
    public mutating func tick(
        now: Date,
        hasActiveLocalOrRemoteWork: Bool,
        advisorEnabled: Bool
    ) -> TickAction {
        guard phase != .inactive else { return .none }
        if case .autoDisconnected = phase { return .none }

        if hasActiveLocalOrRemoteWork {
            lastActivityAt = now
            advisorCheckedForCurrentIdlePeriod = false
            if case .warning = phase {
                phase = .monitoring
            }
            return .none
        }

        if let snoozeUntil, now < snoozeUntil {
            if case .warning = phase {
                phase = .monitoring
            }
            return .none
        }

        switch phase {
        case .monitoring:
            let elapsed = now.timeIntervalSince(lastActivityAt)
            if advisorEnabled && !advisorCheckedForCurrentIdlePeriod && elapsed >= max(60, idleTimeoutSeconds - 30) {
                advisorCheckedForCurrentIdlePeriod = true
                return .requestLocalAdvisorCheck
            }
            if elapsed >= idleTimeoutSeconds {
                let deadline = now.addingTimeInterval(warningDurationSeconds)
                phase = .warning(startedAt: now, deadline: deadline)
                return .enteredWarning(remainingSeconds: Int(warningDurationSeconds))
            }
            return .none

        case .warning(_, let deadline):
            let remaining = Int(ceil(deadline.timeIntervalSince(now)))
            if remaining <= 0 {
                let reason = "Auto-disconnected after \(Int(idleTimeoutSeconds / 60)) min idle + \(Int(warningDurationSeconds / 60)) min countdown to protect Colab Compute Units."
                phase = .autoDisconnected(at: now, reason: reason)
                return .shouldAutoDisconnect(reason: reason)
            }
            return .warningTick(remainingSeconds: remaining)

        case .inactive, .autoDisconnected:
            return .none
        }
    }

    public static func formatCountdown(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let mins = clamped / 60
        let secs = clamped % 60
        return String(format: "%d:%02d", mins, secs)
    }

    // MARK: - Local Small-Model Activity Advisor Prompt & Parser

    public static func buildAdvisorPrompt(
        idleMinutes: Int,
        lastActivity: String,
        gpuName: String,
        burnRatePerHour: Double,
        studioHasDraftText: Bool,
        studioIsRunning: Bool,
        remoteBusy: Bool
    ) -> String {
        """
        You are an idle-credit safety monitor for MaiaChat Desktop.
        Decide whether the user's Google Colab GPU session is still actively needed or appears idle so we can warn before auto-disconnecting to save Compute Units.
        Respond with ONE compact JSON object only: {"decision":"active"|"idle","reason":"short 10-word explanation"}

        Telemetry:
        - GPU: \(gpuName) (~\(String(format: "%.2f", burnRatePerHour)) CU/hr)
        - Minutes since last Colab request: \(idleMinutes)
        - Last activity: \(lastActivity)
        - Code Studio actively running: \(studioIsRunning)
        - Unsent prompt draft in editor: \(studioHasDraftText)
        - Colab worker busy (active request/render/download): \(remoteBusy)
        """
    }

    public static func parseAdvisorResponse(_ raw: String, modelLabel: String, now: Date = Date()) -> ColabIdleAdvisorVerdict? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = trimmed.firstIndex(of: "{"),
              let end = trimmed.lastIndex(of: "}"),
              start <= end else {
            return nil
        }
        let slice = String(trimmed[start...end])
        struct Payload: Decodable {
            let decision: String
            let reason: String?
        }
        guard let data = slice.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(Payload.self, from: data) else {
            return nil
        }
        let decision: ColabIdleAdvisorVerdict.Decision = parsed.decision.lowercased() == "active" ? .active : .idle
        let reason = (parsed.reason?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? (decision == .active ? "User appears to be in an active workflow" : "No recent Colab activity detected")
        return ColabIdleAdvisorVerdict(
            decision: decision,
            reason: String(reason.prefix(160)),
            modelLabel: modelLabel,
            evaluatedAt: now
        )
    }
}
