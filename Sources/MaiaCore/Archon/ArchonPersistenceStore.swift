import Foundation

/// Atomic disk persistence, append-only JSONL decision ledger, and portable `~/.maiachat/policies.json` exporter
/// for MaiaChat's Archon v2 Neuro-Symbolic Policy Kernel.
public actor ArchonPersistenceStore {
    public let fileURL: URL
    public let ledgerURL: URL
    public let portablePoliciesURL: URL

    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public static var defaultDirectoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support", directoryHint: .isDirectory)
        return base.appending(path: "MaiaChat/archon", directoryHint: .isDirectory)
    }

    public static var defaultFileURL: URL {
        defaultDirectoryURL.appending(path: "archon-kernel-v2.json")
    }

    public static var defaultPortablePoliciesURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".maiachat", directoryHint: .isDirectory)
            .appending(path: "policies.json")
    }

    public init(
        fileURL: URL = ArchonPersistenceStore.defaultFileURL,
        portablePoliciesURL: URL? = nil
    ) {
        self.fileURL = fileURL
        self.ledgerURL = fileURL.deletingLastPathComponent().appending(path: "archon-decisions.jsonl")
        self.portablePoliciesURL = portablePoliciesURL
            ?? (fileURL == Self.defaultFileURL
                ? Self.defaultPortablePoliciesURL
                : fileURL.deletingLastPathComponent().appending(path: "policies.json"))

        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func load() -> ArchonKernelSnapshot {
        if let data = try? Data(contentsOf: fileURL),
           var snapshot = try? decoder.decode(ArchonKernelSnapshot.self, from: data) {
            mergePortablePoliciesIfNewer(into: &snapshot)
            return snapshot
        }

        // Clean first-time start (or smooth route/accent migration from legacy v1 store if present).
        var fresh = ArchonKernelSnapshot()
        migrateLegacyVisualAndRoutePreferences(into: &fresh)
        mergePortablePoliciesIfNewer(into: &fresh)
        return fresh
    }

    public func save(_ snapshot: ArchonKernelSnapshot) throws {
        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try encoder.encode(snapshot)
        try data.write(to: fileURL, options: .atomic)

        // Keep `~/.maiachat/policies.json` synced so Windows/Linux Tauri builds & plugins share the exact same policy bundle.
        let portableDir = portablePoliciesURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: portableDir, withIntermediateDirectories: true)
        let bundle = PortablePolicyBundle(
            updatedAt: Date(),
            trustMatrix: snapshot.trustMatrix,
            policies: snapshot.policies
        )
        let bundleData = try encoder.encode(bundle)
        try bundleData.write(to: portablePoliciesURL, options: .atomic)
    }

    /// Appends one immutable `IncidentDecision` line to `archon-decisions.jsonl` (0600 audit trail).
    public func appendDecisionLedger(_ receipt: IncidentDecision) {
        let dir = ledgerURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let compactEnc = JSONEncoder()
        compactEnc.outputFormatting = [.sortedKeys]
        compactEnc.dateEncodingStrategy = .iso8601
        guard var line = try? compactEnc.encode(receipt) else { return }
        line.append(0x0A)
        if !FileManager.default.fileExists(atPath: ledgerURL.path) {
            FileManager.default.createFile(
                atPath: ledgerURL.path,
                contents: line,
                attributes: [.posixPermissions: 0o600]
            )
            return
        }
        guard let handle = try? FileHandle(forWritingTo: ledgerURL) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    }

    public func readDecisionLedgerCount() -> Int {
        guard let text = try? String(contentsOf: ledgerURL, encoding: .utf8) else { return 0 }
        return text.split(whereSeparator: \.isNewline).count
    }

    private func mergePortablePoliciesIfNewer(into snapshot: inout ArchonKernelSnapshot) {
        guard let data = try? Data(contentsOf: portablePoliciesURL),
              let bundle = try? decoder.decode(PortablePolicyBundle.self, from: data) else {
            return
        }
        if snapshot.policies.isEmpty && !bundle.policies.isEmpty {
            snapshot.policies = bundle.policies
            snapshot.trustMatrix = bundle.trustMatrix
        }
    }

    /// Preserves only user-configured accent color, icon style, focus scope, and model routes if upgrading from v1.
    private func migrateLegacyVisualAndRoutePreferences(into snapshot: inout ArchonKernelSnapshot) {
        let legacyURL = fileURL.deletingLastPathComponent().appending(path: "archon-store.json")
        guard let data = try? Data(contentsOf: legacyURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cfg = json["config"] as? [String: Any] else {
            return
        }
        if let hex = cfg["accentHex"] as? String, !hex.isEmpty {
            snapshot.config.accentHex = hex
        }
        if let iconRaw = cfg["iconStyle"] as? String, let icon = ArchonIconStyle(rawValue: iconRaw) {
            snapshot.config.iconStyle = icon
        }
        if let focusRaw = cfg["focusPreset"] as? String, let focus = ArchonFocusPreset(rawValue: focusRaw) {
            snapshot.config.focusPreset = focus
        }
        if let paths = cfg["watchedProjectPaths"] as? [String] {
            snapshot.config.watchedProjectPaths = paths
        }
        if let primaryDict = cfg["primaryRoute"] as? [String: Any],
           let ref = decodeRouteRef(primaryDict) {
            snapshot.config.tier2PrimaryRoute = ref
        }
        if let fbArray = cfg["fallbackRoutes"] as? [[String: Any]] {
            snapshot.config.tier2FallbackRoutes = fbArray.compactMap(decodeRouteRef)
        }
    }

    private func decodeRouteRef(_ dict: [String: Any]) -> ArchonRouteRef? {
        guard let endpointID = dict["endpointID"] as? String,
              let provider = dict["provider"] as? String,
              let modelID = dict["modelID"] as? String,
              let label = dict["label"] as? String else {
            return nil
        }
        return ArchonRouteRef(endpointID: endpointID, provider: provider, modelID: modelID, label: label)
    }
}
