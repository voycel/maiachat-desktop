import Foundation

/// A registration is a read-only reference, never ownership of the selected weights.
public struct DriveModel: Codable, Identifiable, Sendable {
    public let path: String
    public let hint: MediaModelDescriptor.Modality
    private let bookmark: Data?
    public var id: String { path }

    public init(url: URL, hint: MediaModelDescriptor.Modality) {
        path = url.standardizedFileURL.path
        self.hint = hint
        bookmark = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                         includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    func resolve() -> (url: URL, stale: Bool) {
        var stale = false
        if let bookmark, let url = try? URL(resolvingBookmarkData: bookmark,
            options: [.withSecurityScope, .withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale) {
            return (url, stale)
        }
        return (URL(filePath: path), false)
    }

    public func displayPath(_ privacy: PresentationPrivacy) -> String {
        privacy.masksPersonalInfo ? "Path hidden" : path
    }
}

@MainActor public final class DriveModelRegistry {
    private let defaults: UserDefaults
    private let key = "mediaDriveSelections"
    private var scoped = [String: URL]()
    public private(set) var entries: [DriveModel]
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = []
        guard let data = defaults.data(forKey: key), let saved = try? JSONDecoder().decode([DriveModel].self, from: data) else { return }
        var seen = Set<String>()
        for entry in saved {
            let resolved = entry.resolve()
            guard seen.insert(resolved.url.path).inserted else { continue }
            if resolved.url.startAccessingSecurityScopedResource() { scoped[resolved.url.path] = resolved.url }
            if resolved.stale || resolved.url.path != entry.path {
                entries.append(DriveModel(url: resolved.url, hint: entry.hint))
            } else { entries.append(entry) }
        }
        persist()
    }

    deinit { for url in scoped.values { url.stopAccessingSecurityScopedResource() } }

    @discardableResult public func register(_ url: URL, hint: MediaModelDescriptor.Modality) -> DriveModel {
        let entry = DriveModel(url: url, hint: hint)
        entries.removeAll { $0.path == entry.path }
        if scoped[entry.path] == nil, url.startAccessingSecurityScopedResource() { scoped[entry.path] = url }
        entries.append(entry)
        persist()
        return entry
    }

    public func forget(_ entry: DriveModel) {
        scoped.removeValue(forKey: entry.path)?.stopAccessingSecurityScopedResource()
        entries.removeAll { $0.id == entry.id }
        persist()
    }

    private func persist() {
        if entries.isEmpty { defaults.removeObject(forKey: key) }
        else if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: key) }
    }
}

public struct HardwareFit: Sendable {
    public static let pc = [8, 12, 16, 24]
    public static let mac = [16, 24, 32, 36]
    public static let studio = [64, 96, 128, 192, 256]
    public let bytes: UInt64
    public init(bytes: UInt64) { self.bytes = bytes }

    /// Conservative, fully resident estimates. Offloading and shared GPU workloads vary.
    public func fits(_ gb: Int, unified: Bool) -> Bool {
        guard (1...1_000_000).contains(gb) else { return false }
        let total = UInt64(gb) * 1_073_741_824
        let reserve = unified ? max(2 * 1_073_741_824, total / 10) : 0
        return bytes <= total - reserve
    }

    public func tier(_ tiers: [Int], unified: Bool) -> String {
        if let first = tiers.first(where: { fits($0, unified: unified) }) {
            return first == tiers.first ? "All" : "\(first) GB+"
        }
        return tiers == Self.studio ? "Over 256 GB" : "None"
    }

    public static func coldLoad(url: URL, weightBytes: UInt64) -> Bool {
        guard weightBytes > 10_000_000_000 else { return false }
        let resolved = url.resolvingSymlinksInPath()
        if resolved.path.hasPrefix("/Volumes/") { return true }
        return (try? resolved.resourceValues(forKeys: [.volumeIsInternalKey]).volumeIsInternal) == false
    }
}
