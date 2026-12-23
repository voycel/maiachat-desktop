import Foundation

/// Parsed semantic / calver version supporting prerelease precedence (`0.8.6rc1 < 0.8.6`, `v2026.12.06.1`).
public struct SemanticVersion: Comparable, Hashable, Codable, Sendable, CustomStringConvertible {
    public let components: [Int]
    public let prereleaseTag: String?
    public let prereleaseNumber: Int?
    public let raw: String

    public init(components: [Int], prereleaseTag: String? = nil, prereleaseNumber: Int? = nil, raw: String? = nil) {
        self.components = components
        self.prereleaseTag = prereleaseTag
        self.prereleaseNumber = prereleaseNumber
        self.raw = raw ?? components.map(String.init).joined(separator: ".")
    }

    public var description: String { raw }

    public static func parse(_ input: String) -> SemanticVersion? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let noPrefix = (trimmed.hasPrefix("v") || trimmed.hasPrefix("V")) ? String(trimmed.dropFirst()) : trimmed
        // Drop build metadata (+1, +abc) for comparison while preserving original raw.
        let withoutBuild = noPrefix.split(separator: "+", maxSplits: 1).first.map(String.init) ?? noPrefix

        let pattern = #"^(\d+(?:\.\d+){0,3})(?:[-.]?(rc|beta|alpha|dev|pre|a|b)[-.]?(\d+)?)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(withoutBuild.startIndex..., in: withoutBuild)
        guard let match = regex.firstMatch(in: withoutBuild, range: range),
              let numsRange = Range(match.range(at: 1), in: withoutBuild) else {
            return nil
        }

        let nums = withoutBuild[numsRange].split(separator: ".").compactMap { Int($0) }
        guard !nums.isEmpty else { return nil }

        var preTag: String?
        if match.range(at: 2).location != NSNotFound, let r = Range(match.range(at: 2), in: withoutBuild) {
            preTag = String(withoutBuild[r]).lowercased()
        }
        var preNum: Int?
        if match.range(at: 3).location != NSNotFound, let r = Range(match.range(at: 3), in: withoutBuild) {
            preNum = Int(withoutBuild[r])
        }

        return SemanticVersion(components: nums, prereleaseTag: preTag, prereleaseNumber: preNum, raw: noPrefix)
    }

    private static func prereleaseRank(_ tag: String?) -> Int {
        guard let tag else { return 100 } // Final release beats any prerelease
        switch tag {
        case "rc": return 40
        case "pre": return 35
        case "beta", "b": return 30
        case "alpha", "a": return 20
        case "dev": return 10
        default: return 15
        }
    }

    public static func < (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for i in 0..<count {
            let l = i < lhs.components.count ? lhs.components[i] : 0
            let r = i < rhs.components.count ? rhs.components[i] : 0
            if l != r { return l < r }
        }
        let lr = prereleaseRank(lhs.prereleaseTag)
        let rr = prereleaseRank(rhs.prereleaseTag)
        if lr != rr { return lr < rr }
        if lhs.prereleaseTag != nil || rhs.prereleaseTag != nil {
            return (lhs.prereleaseNumber ?? 0) < (rhs.prereleaseNumber ?? 0)
        }
        return false
    }

    public static func == (lhs: SemanticVersion, rhs: SemanticVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }

    public func hash(into hasher: inout Hasher) {
        var normalized = components
        while normalized.count > 1 && normalized.last == 0 {
            normalized.removeLast()
        }
        hasher.combine(normalized)
        hasher.combine(Self.prereleaseRank(prereleaseTag))
        hasher.combine(prereleaseNumber ?? 0)
    }
}

/// Result of comparing an engine's installed version against its upstream release source.
public struct EngineUpdateStatus: Identifiable, Hashable, Codable, Sendable {
    public let engineID: EngineID
    public var id: EngineID { engineID }
    public let installedVersion: String?
    public let latestVersion: String?
    public let hasUpdate: Bool
    public let releaseURL: URL?
    public let releaseNotes: String?
    public let updateCommand: String
    public let checkedAt: Date
    public let errorMessage: String?

    public init(
        engineID: EngineID,
        installedVersion: String?,
        latestVersion: String?,
        hasUpdate: Bool,
        releaseURL: URL? = nil,
        releaseNotes: String? = nil,
        updateCommand: String,
        checkedAt: Date = Date(),
        errorMessage: String? = nil
    ) {
        self.engineID = engineID
        self.installedVersion = installedVersion
        self.latestVersion = latestVersion
        self.hasUpdate = hasUpdate
        self.releaseURL = releaseURL
        self.releaseNotes = releaseNotes
        self.updateCommand = updateCommand
        self.checkedAt = checkedAt
        self.errorMessage = errorMessage
    }
}

/// Checks upstream versions for all 13 local engines concurrently with a 24-hour in-memory cache.
public actor EngineUpdateChecker {
    public static let defaultCacheTTL: TimeInterval = 24 * 60 * 60

    private let session: URLSession
    private let homeDirectory: URL
    private let cacheTTL: TimeInterval
    private var cache: [EngineID: EngineUpdateStatus] = [:]

    public init(
        session: URLSession? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        cacheTTL: TimeInterval = EngineUpdateChecker.defaultCacheTTL
    ) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 8
            config.timeoutIntervalForResource = 12
            config.urlCache = nil
            self.session = URLSession(configuration: config)
        }
        self.homeDirectory = homeDirectory
        self.cacheTTL = cacheTTL
    }

    /// Checks upstream versions for all supplied engines concurrently, honoring the 24h cache unless `forceRefresh` is true.
    public func checkAll(
        statuses: [EngineStatus],
        forceRefresh: Bool = false
    ) async -> [EngineID: EngineUpdateStatus] {
        await withTaskGroup(of: (EngineID, EngineUpdateStatus).self) { group in
            for status in statuses {
                group.addTask {
                    let result = await self.check(status: status, forceRefresh: forceRefresh)
                    return (status.descriptor.id, result)
                }
            }
            var out: [EngineID: EngineUpdateStatus] = [:]
            for await (id, update) in group {
                out[id] = update
            }
            return out
        }
    }

    /// Checks a single engine against its upstream update source.
    public func check(status: EngineStatus, forceRefresh: Bool = false) async -> EngineUpdateStatus {
        let now = Date()
        if !forceRefresh,
           let cached = cache[status.descriptor.id],
           cached.installedVersion == status.installedVersion,
           now.timeIntervalSince(cached.checkedAt) < cacheTTL {
            return cached
        }

        let descriptor = status.descriptor
        var latestVersion: String?
        var releaseURL: URL? = descriptor.websiteURL
        var releaseNotes: String?
        var errorMessage: String?

        switch descriptor.updateSource {
        case .githubRelease(let owner, let repo, let includePrereleases):
            if let release = await fetchGitHubRelease(owner: owner, repo: repo, includePrereleases: includePrereleases) {
                latestVersion = release.version
                releaseURL = release.url ?? descriptor.websiteURL
                releaseNotes = release.notes
            } else {
                errorMessage = "Could not query GitHub releases for \(owner)/\(repo)."
            }

        case .strataFeed(let feedURL):
            if let feed = await fetchStrataFeed(url: feedURL) {
                latestVersion = feed.version
                releaseURL = feed.url ?? descriptor.websiteURL
                releaseNotes = feed.notes
            } else {
                errorMessage = "Could not load Strata release feed."
            }

        case .homebrewFormula(let tapFormula, let githubOwner, let githubRepo):
            if let brew = await checkBrewFormula(tapFormula) {
                latestVersion = brew.version
            }
            if latestVersion == nil, let owner = githubOwner, let repo = githubRepo,
               let release = await fetchGitHubRelease(owner: owner, repo: repo, includePrereleases: false) {
                latestVersion = release.version
                releaseURL = release.url ?? descriptor.websiteURL
                releaseNotes = release.notes
            }
            if latestVersion == nil {
                errorMessage = "Could not determine latest Homebrew version for \(tapFormula)."
            }

        case .qwegnLocalState(let stateFile, let owner, let repo):
            let localState = readQwegnLocalUpdateState(stateFile: stateFile)
            let remote = await fetchGitHubRelease(owner: owner, repo: repo, includePrereleases: false)
            let picked = Self.pickNewerRelease(localState, remote)
            latestVersion = picked?.version
            releaseURL = picked?.url ?? descriptor.websiteURL
            releaseNotes = picked?.notes
            if latestVersion == nil {
                errorMessage = "Could not inspect Qwegn release metadata."
            }

        case .cliCheck(let arguments, let githubOwner, let githubRepo):
            if let binary = status.resolvedBinaryPath,
               let output = await LocalEngineScanner.runCommandWithTimeout(
                   executable: binary,
                   arguments: arguments,
                   timeoutSeconds: 4.0
               ) {
                if let parsed = LocalEngineScanner.parseVersion(from: output) {
                    latestVersion = parsed
                } else if output.lowercased().contains("up to date") || output.lowercased().contains("already latest") {
                    latestVersion = status.installedVersion
                }
            }
            if latestVersion == nil, let owner = githubOwner, let repo = githubRepo,
               let release = await fetchGitHubRelease(owner: owner, repo: repo, includePrereleases: false) {
                latestVersion = release.version
                releaseURL = release.url ?? descriptor.websiteURL
                releaseNotes = release.notes
            }

        case .manual(let websiteURL):
            latestVersion = status.installedVersion
            releaseURL = websiteURL
        }

        let hasUpdate = Self.isUpdateAvailable(installed: status.installedVersion, latest: latestVersion)
        let result = EngineUpdateStatus(
            engineID: descriptor.id,
            installedVersion: status.installedVersion,
            latestVersion: latestVersion,
            hasUpdate: hasUpdate,
            releaseURL: releaseURL,
            releaseNotes: releaseNotes,
            updateCommand: descriptor.updateCommand,
            checkedAt: now,
            errorMessage: latestVersion == nil ? errorMessage : nil
        )
        cache[descriptor.id] = result
        return result
    }

    /// Clears the in-memory update cache.
    public func clearCache() {
        cache.removeAll()
    }

    // MARK: - Pure Static Comparison & Parsers (Unit-Testable)

    public struct ParsedRelease: Hashable, Sendable {
        public let version: String
        public let url: URL?
        public let notes: String?

        public init(version: String, url: URL? = nil, notes: String? = nil) {
            self.version = version
            self.url = url
            self.notes = notes
        }
    }

    /// Returns `true` when `latest` parses as strictly newer than `installed`.
    public static func isUpdateAvailable(installed: String?, latest: String?) -> Bool {
        guard let installed, let latest,
              let installedVer = SemanticVersion.parse(installed),
              let latestVer = SemanticVersion.parse(latest) else {
            return false
        }
        return latestVer > installedVer
    }

    /// Parses either a single GitHub `/releases/latest` JSON object or a `/releases` JSON array.
    public static func parseGitHubReleaseJSON(_ data: Data, includePrereleases: Bool) -> ParsedRelease? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let items: [[String: Any]]
        if let single = obj as? [String: Any] {
            items = [single]
        } else if let array = obj as? [[String: Any]] {
            items = array
        } else {
            return nil
        }

        let candidates = items.filter { item in
            if (item["draft"] as? Bool) == true { return false }
            if !includePrereleases && (item["prerelease"] as? Bool) == true { return false }
            return true
        }

        for item in candidates {
            let tag = (item["tag_name"] as? String) ?? (item["name"] as? String)
            guard let tag, let parsed = LocalEngineScanner.parseVersion(from: tag) else { continue }
            let url = (item["html_url"] as? String).flatMap(URL.init(string:))
            let notes = item["body"] as? String
            return ParsedRelease(version: parsed, url: url, notes: notes)
        }
        return nil
    }

    /// Parses Strata's signed `strata-feed.json` payload.
    public static func parseStrataFeedJSON(_ data: Data) -> ParsedRelease? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        // Support top-level version/app_version or nested app/desktop/cli objects.
        let nestedKeys = ["app", "desktop", "cli", "latest", "release"]
        var versionStrings: [String] = []
        for key in ["version", "app_version", "tag", "latest_version"] {
            if let v = obj[key] as? String { versionStrings.append(v) }
        }
        for key in nestedKeys {
            if let sub = obj[key] as? [String: Any] {
                for vKey in ["version", "tag", "latest"] {
                    if let v = sub[vKey] as? String { versionStrings.append(v) }
                }
            }
        }
        let best = versionStrings
            .compactMap { raw -> (SemanticVersion, String)? in
                guard let parsed = LocalEngineScanner.parseVersion(from: raw),
                      let sem = SemanticVersion.parse(parsed) else { return nil }
                return (sem, parsed)
            }
            .max { $0.0 < $1.0 }
        guard let best else { return nil }
        let urlString = (obj["release_url"] as? String)
            ?? (obj["html_url"] as? String)
            ?? ((obj["app"] as? [String: Any])?["url"] as? String)
        return ParsedRelease(
            version: best.1,
            url: urlString.flatMap(URL.init(string:)),
            notes: obj["notes"] as? String
        )
    }

    /// Parses Qwegn's `~/.qwg/update-state.json` file.
    public static func parseQwegnUpdateStateJSON(_ data: Data) -> ParsedRelease? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let cached = obj["cachedRelease"] as? [String: Any] else {
            return nil
        }
        let rawVersion = (cached["version"] as? String) ?? (cached["tagName"] as? String)
        guard let rawVersion, let version = LocalEngineScanner.parseVersion(from: rawVersion) else {
            return nil
        }
        let url = (cached["htmlURL"] as? String).flatMap(URL.init(string:))
        let notes = cached["notes"] as? String
        return ParsedRelease(version: version, url: url, notes: notes)
    }

    /// Parses `brew info --json=v2 <formula>` output.
    public static func parseBrewInfoJSON(_ data: Data) -> ParsedRelease? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let formulae = obj["formulae"] as? [[String: Any]],
              let first = formulae.first,
              let versions = first["versions"] as? [String: Any],
              let stable = versions["stable"] as? String,
              let parsed = LocalEngineScanner.parseVersion(from: stable) else {
            return nil
        }
        let url = (first["homepage"] as? String).flatMap(URL.init(string:))
        return ParsedRelease(version: parsed, url: url, notes: nil)
    }

    private static func pickNewerRelease(_ lhs: ParsedRelease?, _ rhs: ParsedRelease?) -> ParsedRelease? {
        switch (lhs, rhs) {
        case (nil, nil): return nil
        case (let a?, nil): return a
        case (nil, let b?): return b
        case (let a?, let b?):
            guard let av = SemanticVersion.parse(a.version), let bv = SemanticVersion.parse(b.version) else {
                return b
            }
            return av >= bv ? a : b
        }
    }

    // MARK: - Network & Local Fetchers

    private func fetchGitHubRelease(owner: String, repo: String, includePrereleases: Bool) async -> ParsedRelease? {
        let path = includePrereleases
            ? "https://api.github.com/repos/\(owner)/\(repo)/releases?per_page=10"
            : "https://api.github.com/repos/\(owner)/\(repo)/releases/latest"
        guard let url = URL(string: path) else { return nil }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("MaiaChat-macOS", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            return Self.parseGitHubReleaseJSON(data, includePrereleases: includePrereleases)
        } catch {
            return nil
        }
    }

    private func fetchStrataFeed(url: URL) async -> ParsedRelease? {
        var req = URLRequest(url: url)
        req.setValue("MaiaChat-macOS", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            return Self.parseStrataFeedJSON(data)
        } catch {
            return nil
        }
    }

    private func readQwegnLocalUpdateState(stateFile: String) -> ParsedRelease? {
        let path = stateFile.hasPrefix("~/")
            ? homeDirectory.path + "/" + stateFile.dropFirst(2)
            : stateFile
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        return Self.parseQwegnUpdateStateJSON(data)
    }

    private func checkBrewFormula(_ tapFormula: String) async -> ParsedRelease? {
        let brewPath = FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/brew")
            ? "/opt/homebrew/bin/brew"
            : "/usr/local/bin/brew"
        guard FileManager.default.isExecutableFile(atPath: brewPath) else { return nil }
        guard let output = await LocalEngineScanner.runCommandWithTimeout(
            executable: brewPath,
            arguments: ["info", "--json=v2", tapFormula],
            timeoutSeconds: 6.0
        ) else {
            return nil
        }
        // Extract JSON object from stdout (ignoring any trailing brew stderr hints).
        guard let start = output.firstIndex(of: "{"),
              let end = output.lastIndex(of: "}") else {
            return nil
        }
        let jsonData = Data(output[start...end].utf8)
        return Self.parseBrewInfoJSON(jsonData)
    }
}
