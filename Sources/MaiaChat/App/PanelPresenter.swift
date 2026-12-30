import AppKit
import Foundation
import MaiaCore
import UniformTypeIdentifiers

/// Centralized, non-blocking macOS `NSOpenPanel` presenter.
///
/// Prevents two classic macOS / SwiftUI failure modes:
/// 1. Nested synchronous `runModal()` hangs when invoked inside an active SwiftUI `.sheet`
///    (uses `beginSheetModal(for:)` on top-level windows and async `begin(_:)` when a sheet is open).
/// 2. Stale on-disk app bundle XPC deadlocks: if `/Applications/MaiaChat.app` was replaced on disk
///    while this process stayed running, macOS's `com.apple.appkit.xpc.openAndSavePanelService`
///    can stall indefinitely with a spinning beachball; detecting the changed executable inode/mtime
///    lets us prompt for a clean relaunch instead of freezing the UI.
@MainActor
enum PanelPresenter {
    private struct BundleFingerprint: Equatable {
        let executablePath: String
        let inode: UInt64
        let mtimeSeconds: TimeInterval
    }

    private static var launchFingerprint: BundleFingerprint?
    private static var isPresenting = false

    /// Captures the launched app executable's inode and modification time so we can detect
    /// if the `.app` bundle on disk is replaced underneath a running session.
    static func recordLaunchBundleFingerprint() {
        guard launchFingerprint == nil else { return }
        launchFingerprint = currentBundleFingerprint()
    }

    /// Returns `true` when the running `.app` bundle's on-disk executable has been replaced since launch.
    static func isRunningBundleStaleOnDisk() -> Bool {
        guard let launch = launchFingerprint,
              let current = currentBundleFingerprint() else {
            return false
        }
        return launch.inode != current.inode || abs(launch.mtimeSeconds - current.mtimeSeconds) > 0.5
    }

    private static func currentBundleFingerprint() -> BundleFingerprint? {
        let bundleURL = Bundle.main.bundleURL
        guard bundleURL.pathExtension.lowercased() == "app",
              let execURL = Bundle.main.executableURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: execURL.path) else {
            return nil
        }
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        guard inode != 0 else { return nil }
        return BundleFingerprint(executablePath: execURL.path, inode: inode, mtimeSeconds: mtime)
    }

    /// Presents an asynchronous `NSOpenPanel` configured by `configure`, invoking `onSelection` on the main actor.
    static func open(
        title: String? = nil,
        message: String? = nil,
        prompt: String? = nil,
        initialDirectory: URL? = nil,
        canChooseFiles: Bool = false,
        canChooseDirectories: Bool = true,
        allowsMultipleSelection: Bool = false,
        canCreateDirectories: Bool = true,
        allowedContentTypes: [UTType]? = nil,
        onSelection: @escaping @MainActor (URL) -> Void
    ) {
        recordLaunchBundleFingerprint()

        if isRunningBundleStaleOnDisk() {
            promptRelaunchForUpdatedApp()
            return
        }

        guard !isPresenting else { return }
        isPresenting = true

        let panel = NSOpenPanel()
        if let title { panel.title = title }
        if let message { panel.message = message }
        if let prompt { panel.prompt = prompt }
        panel.canChooseFiles = canChooseFiles
        panel.canChooseDirectories = canChooseDirectories
        panel.allowsMultipleSelection = allowsMultipleSelection
        panel.canCreateDirectories = canCreateDirectories
        if let allowedContentTypes {
            panel.allowedContentTypes = allowedContentTypes
        }
        panel.directoryURL = resolvedExistingDirectory(initialDirectory)

        NSApp.activate(ignoringOtherApps: true)

        let finish: @Sendable (NSApplication.ModalResponse) -> Void = { response in
            Task { @MainActor in
                isPresenting = false
                guard response == .OK, let url = panel.url else { return }
                onSelection(url.standardizedFileURL)
            }
        }

        // Present as an attached sheet only on a top-level visible window with no active sheet.
        // When invoked from inside a SwiftUI `.sheet` (e.g. NewProjectSheet), use non-blocking `begin(_:)`
        // so AppKit never nests modal sheet sessions or stalls the runloop.
        if let window = preferredHostWindowForSheet() {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private static func preferredHostWindowForSheet() -> NSWindow? {
        guard let candidate = NSApp.keyWindow ?? NSApp.mainWindow,
              candidate.isVisible,
              candidate.sheetParent == nil,
              candidate.attachedSheet == nil,
              !(candidate is NSPanel) else {
            return nil
        }
        return candidate
    }

    private static func resolvedExistingDirectory(_ requested: URL?) -> URL {
        let fm = FileManager.default
        let candidates: [URL] = [
            requested,
            WorkspaceManager.defaultProjectsParentURL,
            fm.homeDirectoryForCurrentUser,
        ].compactMap { $0 }

        for url in candidates {
            let standardized = url.standardizedFileURL
            if WorkspaceManager.isInternalAgentDirectory(standardized.path) { continue }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: standardized.path, isDirectory: &isDir), isDir.boolValue {
                return standardized
            }
        }
        return fm.homeDirectoryForCurrentUser
    }

    private static func promptRelaunchForUpdatedApp() {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Relaunch MaiaChat to open folders"
        alert.informativeText = "MaiaChat was updated on disk while this window was open. macOS requires a quick relaunch before Finder folder pickers can reconnect."
        alert.addButton(withTitle: "Relaunch Now")
        alert.addButton(withTitle: "Cancel")

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let bundlePath = Bundle.main.bundleURL.path
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        launcher.arguments = ["-n", bundlePath]
        try? launcher.run()
        NSApp.terminate(nil)
    }
}
