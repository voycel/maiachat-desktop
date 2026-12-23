import Carbon.HIToolbox

/// Global Carbon hotkeys (zero Accessibility permission required):
/// - `⌥Space` (id 1): Opens Quick Ask from any app.
/// - `⌃⌥⎋` (id 2): Instant Computer-Use Panic-Stop from any app.
@MainActor
final class HotKey {
    private static let signature = OSType(0x4D41_4941) // "MAIA"
    fileprivate static let quickAskID: UInt32 = 1
    fileprivate static let panicStopID: UInt32 = 2

    private var hotKey: EventHotKeyRef?
    private var panicHotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    fileprivate static var quickAskAction: (() -> Void)?
    fileprivate static var panicStopAction: (() -> Void)?

    var isRegistered: Bool { hotKey != nil }
    var isPanicStopRegistered: Bool { panicHotKey != nil }

    private func ensureHandlerInstalled() {
        guard handler == nil else { return }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), hotKeyPressed, 1, &pressed, nil, &handler)
    }

    private func removeHandlerIfUnused() {
        if hotKey == nil && panicHotKey == nil, let handler {
            RemoveEventHandler(handler)
            self.handler = nil
        }
    }

    func register(_ action: @escaping () -> Void) {
        unregister()
        Self.quickAskAction = action
        ensureHandlerInstalled()
        let id = EventHotKeyID(signature: Self.signature, id: Self.quickAskID)
        let status = RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), id, GetApplicationEventTarget(), 0, &hotKey)
        if status != noErr { unregister() } // Another app owns ⌥Space; the menu-bar item still works.
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        removeHandlerIfUnused()
    }

    /// Registers `⌃⌥⎋` globally as an instant zero-permission Computer-Use Panic-Stop hotkey.
    func registerPanicStop(_ action: @escaping () -> Void) {
        unregisterPanicStop()
        Self.panicStopAction = action
        ensureHandlerInstalled()
        let id = EventHotKeyID(signature: Self.signature, id: Self.panicStopID)
        let status = RegisterEventHotKey(
            UInt32(kVK_Escape),
            UInt32(controlKey | optionKey),
            id,
            GetApplicationEventTarget(),
            0,
            &panicHotKey
        )
        if status != noErr { unregisterPanicStop() }
    }

    func unregisterPanicStop() {
        if let panicHotKey { UnregisterEventHotKey(panicHotKey) }
        panicHotKey = nil
        removeHandlerIfUnused()
    }
}

/// Carbon calls this on the main thread's event loop.
private func hotKeyPressed(_: EventHandlerCallRef?, _ event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    var hotKeyID = EventHotKeyID()
    if let event {
        GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
    }
    MainActor.assumeIsolated {
        if hotKeyID.id == HotKey.panicStopID {
            HotKey.panicStopAction?()
        } else {
            HotKey.quickAskAction?()
        }
    }
    return noErr
}
