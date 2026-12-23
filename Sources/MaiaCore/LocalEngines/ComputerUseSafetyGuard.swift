import Foundation
import os

/// Defines which macOS applications local Computer-Use actions are permitted to interact with.
public enum ComputerControlScope: String, CaseIterable, Codable, Hashable, Sendable {
    /// Restricts pointer and keyboard automation strictly to major web browsers.
    case browserOnly = "browser_only"
    /// Allows interaction with visible GUI apps except protected security/system apps unless explicitly overridden.
    case allOpenApps = "all_open_apps"

    public var displayName: String {
        switch self {
        case .browserOnly:
            return "Browser Only"
        case .allOpenApps:
            return "All Open Apps"
        }
    }
}

/// Decision produced by `ComputerUseSafetyGuard` before executing any mouse or keyboard action.
public enum ComputerUseActionDecision: Equatable, Sendable {
    case allow
    case requiresConfirmation(reasons: [String])
    case blocked(reason: String)

    public var isAllowedWithoutPrompt: Bool {
        if case .allow = self { return true }
        return false
    }

    public var isBlocked: Bool {
        if case .blocked = self { return true }
        return false
    }
}

/// Thread-safe safety guardrail enforcing app-scope allowlists, sensitive-action confirmation,
/// per-turn action budgets, timeouts, and an instant Panic-Stop kill switch for local Computer-Use.
public final class ComputerUseSafetyGuard: Sendable {
    /// Process-wide shared guard instance used for global Panic-Stop coordination.
    public static let shared = ComputerUseSafetyGuard()

    /// Default allowed web browser bundle identifiers for `.browserOnly` scope.
    public static let defaultBrowserBundleIDs: Set<String> = [
        "com.apple.safari",
        "com.google.chrome",
        "com.google.chrome.canary",
        "company.thebrowser.browser", // Arc
        "com.brave.browser",
        "org.mozilla.firefox",
        "com.microsoft.edgemac",
        "app.zen-browser.zen",
    ]

    /// Normalized browser display names accepted in `.browserOnly` scope.
    public static let defaultBrowserNames: Set<String> = [
        "safari",
        "chrome",
        "google chrome",
        "google chrome canary",
        "arc",
        "brave",
        "brave browser",
        "firefox",
        "microsoft edge",
        "edge",
        "zen",
        "zen browser",
    ]

    /// Protected system and credential-vault bundle identifiers excluded by default even under `.allOpenApps`.
    public static let defaultProtectedBundleIDs: Set<String> = [
        "com.apple.systempreferences",
        "com.apple.systemsettings",
        "com.apple.keychainaccess",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.apple.passwords",
        "com.apple.terminal",
        "com.googlecode.iterm2",
        "dev.warp.warp-stable",
        "com.mitchellh.ghostty",
    ]

    /// Protected application names excluded by default under `.allOpenApps` unless explicitly allowlisted.
    public static let defaultProtectedAppNames: Set<String> = [
        "system settings",
        "system preferences",
        "keychain access",
        "passwords",
        "1password",
        "bitwarden",
        "terminal",
        "iterm",
        "iterm2",
        "warp",
        "ghostty",
    ]

    /// Keyword triggers that require explicit user confirmation before executing.
    public static let sensitiveActionPatterns: [(label: String, pattern: String)] = [
        ("payment / purchase", #"\b(pay|payment|checkout|check out|purchase|buy now|place order|confirm order|billing)\b"#),
        ("financial transfer", #"\b(transfer|wire|wire transfer|send money|withdraw|deposit|bank)\b"#),
        ("destructive deletion", #"\b(delete|remove account|erase|wipe|destroy|drop table|rm\s+-rf|format disk)\b"#),
        ("credentials / login", #"\b(password|passcode|login|log in|sign in|signin|2fa|otp|secret key|api key|token|keychain)\b"#),
        ("irreversible submission", #"\b(submit|publish|send|post message|tweet|deploy|merge|push)\b"#),
    ]

    private struct State: Sendable {
        var scope: ComputerControlScope
        var maxActionsPerTurn: Int
        var actionTimeoutSeconds: TimeInterval
        var actionsTakenThisTurn: Int
        var isPanicked: Bool
        var panicReason: String?
        var explicitlyAllowedApps: Set<String>
    }

    private let stateLock: OSAllocatedUnfairLock<State>

    public init(
        scope: ComputerControlScope = .browserOnly,
        maxActionsPerTurn: Int = 12,
        actionTimeoutSeconds: TimeInterval = 15,
        explicitlyAllowedApps: Set<String> = []
    ) {
        let initial = State(
            scope: scope,
            maxActionsPerTurn: max(1, maxActionsPerTurn),
            actionTimeoutSeconds: max(1, actionTimeoutSeconds),
            actionsTakenThisTurn: 0,
            isPanicked: false,
            panicReason: nil,
            explicitlyAllowedApps: Set(explicitlyAllowedApps.map { Self.normalize($0) })
        )
        self.stateLock = OSAllocatedUnfairLock(initialState: initial)
    }

    // MARK: - Configuration & Limits

    public var scope: ComputerControlScope {
        get { stateLock.withLock { $0.scope } }
        set { stateLock.withLock { $0.scope = newValue } }
    }

    public var maxActionsPerTurn: Int {
        get { stateLock.withLock { $0.maxActionsPerTurn } }
        set { stateLock.withLock { $0.maxActionsPerTurn = max(1, newValue) } }
    }

    public var actionTimeoutSeconds: TimeInterval {
        get { stateLock.withLock { $0.actionTimeoutSeconds } }
        set { stateLock.withLock { $0.actionTimeoutSeconds = max(1, newValue) } }
    }

    public var actionsTakenThisTurn: Int {
        stateLock.withLock { $0.actionsTakenThisTurn }
    }

    public var remainingActionsInTurn: Int {
        stateLock.withLock { max(0, $0.maxActionsPerTurn - $0.actionsTakenThisTurn) }
    }

    /// Explicitly allows a protected app (by name or bundle ID) when running in `.allOpenApps` scope.
    public func allowProtectedApp(_ appNameOrBundleID: String) {
        let normalized = Self.normalize(appNameOrBundleID)
        guard !normalized.isEmpty else { return }
        stateLock.withLock { _ = $0.explicitlyAllowedApps.insert(normalized) }
    }

    public func resetTurnCounter() {
        stateLock.withLock { $0.actionsTakenThisTurn = 0 }
    }

    /// Consumes one step from the per-turn budget. Returns `false` if panicked or budget exhausted.
    @discardableResult
    public func consumeActionBudget() -> Bool {
        stateLock.withLock { state in
            guard !state.isPanicked else { return false }
            guard state.actionsTakenThisTurn < state.maxActionsPerTurn else { return false }
            state.actionsTakenThisTurn += 1
            return true
        }
    }

    // MARK: - Panic Stop

    public var isPanicked: Bool {
        stateLock.withLock { $0.isPanicked }
    }

    public var panicReason: String? {
        stateLock.withLock { $0.panicReason }
    }

    /// Immediately halts all further Computer-Use actions until the user explicitly calls `resetPanicStop()`.
    public func triggerPanicStop(reason: String = "User triggered Panic-Stop") {
        stateLock.withLock { state in
            state.isPanicked = true
            state.panicReason = reason
        }
    }

    /// Clears the Panic-Stop latch after the user reviews screen state and chooses to resume.
    public func resetPanicStop() {
        stateLock.withLock { state in
            state.isPanicked = false
            state.panicReason = nil
        }
    }

    // MARK: - Scope & Sensitive Action Checks

    /// Returns `true` if `appName` / `bundleID` is permitted under the specified (or current) scope.
    public func isAppAllowed(
        appName: String?,
        bundleID: String? = nil,
        scope overrideScope: ComputerControlScope? = nil
    ) -> Bool {
        let snapshot = stateLock.withLock { $0 }
        let activeScope = overrideScope ?? snapshot.scope
        let normalizedName = Self.normalize(appName ?? "")
        let normalizedBundle = Self.normalize(bundleID ?? "")

        switch activeScope {
        case .browserOnly:
            if !normalizedBundle.isEmpty && Self.defaultBrowserBundleIDs.contains(normalizedBundle) {
                return true
            }
            if !normalizedName.isEmpty && Self.defaultBrowserNames.contains(normalizedName) {
                return true
            }
            return false

        case .allOpenApps:
            // Must identify an actual app target when checking scope.
            if normalizedName.isEmpty && normalizedBundle.isEmpty {
                return false
            }
            let isExplicitlyAllowed =
                (!normalizedName.isEmpty && snapshot.explicitlyAllowedApps.contains(normalizedName)) ||
                (!normalizedBundle.isEmpty && snapshot.explicitlyAllowedApps.contains(normalizedBundle))
            if isExplicitlyAllowed {
                return true
            }
            if !normalizedBundle.isEmpty && Self.defaultProtectedBundleIDs.contains(normalizedBundle) {
                return false
            }
            if !normalizedName.isEmpty && Self.defaultProtectedAppNames.contains(normalizedName) {
                return false
            }
            return true
        }
    }

    /// Returns human-readable risk labels if the instruction or target app touches sensitive operations
    /// (payments, transfers, deletion, passwords/logins, or irreversible submissions/publishing/sending).
    public func matchedSensitiveReasons(instruction: String, appName: String? = nil) -> [String] {
        let trimmed = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        var reasons: [String] = []
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)

        for (label, pattern) in Self.sensitiveActionPatterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               regex.firstMatch(in: trimmed, options: [], range: range) != nil
            {
                reasons.append(label)
            }
        }

        if let appName {
            let normalizedApp = Self.normalize(appName)
            if Self.defaultProtectedAppNames.contains(normalizedApp) || Self.defaultProtectedBundleIDs.contains(normalizedApp) {
                reasons.append("protected app (\(appName))")
            }
        }

        return reasons
    }

    /// Returns `true` when explicit user confirmation is required before executing `instruction`.
    public func requiresConfirmation(instruction: String, appName: String? = nil) -> Bool {
        !matchedSensitiveReasons(instruction: instruction, appName: appName).isEmpty
    }

    /// Full pre-flight evaluation combining Panic-Stop, per-turn action budget, scope policy,
    /// and sensitive-action confirmation gating.
    public func evaluateAction(
        instruction: String,
        targetAppName: String?,
        targetBundleID: String? = nil,
        scope overrideScope: ComputerControlScope? = nil,
        userConfirmedSensitive: Bool = false
    ) -> ComputerUseActionDecision {
        let snapshot = stateLock.withLock { $0 }
        let activeScope = overrideScope ?? snapshot.scope

        if snapshot.isPanicked {
            let detail = snapshot.panicReason ?? "Panic-Stop is active"
            return .blocked(reason: "Panic-Stop active: \(detail). Reset Panic-Stop before continuing.")
        }

        if snapshot.actionsTakenThisTurn >= snapshot.maxActionsPerTurn {
            return .blocked(
                reason: "Per-turn Computer-Use action limit reached (\(snapshot.actionsTakenThisTurn)/\(snapshot.maxActionsPerTurn))."
            )
        }

        let trimmedInstruction = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedInstruction.isEmpty {
            return .blocked(reason: "Computer-Use instruction cannot be empty.")
        }

        if !isAppAllowed(appName: targetAppName, bundleID: targetBundleID, scope: activeScope) {
            let displayTarget = targetAppName ?? targetBundleID ?? "Unknown App"
            switch activeScope {
            case .browserOnly:
                return .blocked(
                    reason: "Target app '\(displayTarget)' is blocked under Browser-Only scope. Switch scope to All Open Apps or target a browser (Safari, Chrome, Arc, Brave, Firefox, Edge)."
                )
            case .allOpenApps:
                return .blocked(
                    reason: "Target app '\(displayTarget)' is a protected security/system app and cannot be controlled unless explicitly allowlisted."
                )
            }
        }

        let sensitiveReasons = matchedSensitiveReasons(instruction: trimmedInstruction, appName: targetAppName)
        if !sensitiveReasons.isEmpty && !userConfirmedSensitive {
            return .requiresConfirmation(reasons: sensitiveReasons)
        }

        return .allow
    }

    private static func normalize(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
