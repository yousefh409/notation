import AppKit

/// Monitors a single non-recording action hotkey. Unlike the main push-to-talk
/// hotkey, this fires once on key-down — no press/release pair.
///
/// Default binding for reset-memory: ⌃⌥R (Control+Option+R, keyCode 15).
final class SecondaryHotkey {
    var onTrigger: (() -> Void)?

    private let keyCode: UInt16
    private let requiredFlags: NSEvent.ModifierFlags

    private var globalMonitor: Any?
    private var localMonitor: Any?

    init(keyCode: UInt16, requiredFlags: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.requiredFlags = requiredFlags
    }

    func register() {
        unregister()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event: event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.handle(event: event)
            return event
        }
    }

    func unregister() {
        if let m = globalMonitor { NSEvent.removeMonitor(m) }
        if let m = localMonitor { NSEvent.removeMonitor(m) }
        globalMonitor = nil
        localMonitor = nil
    }

    private func handle(event: NSEvent) {
        guard event.keyCode == keyCode, !event.isARepeat else { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(requiredFlags) { onTrigger?() }
    }
}
