import AppKit
import Carbon.HIToolbox

/// Global push-to-talk hotkey: ⌥ Space.
/// - Hold mode (default): press-and-hold to talk, release to send.
/// - Toggle mode: tap to start, tap again to send.
/// - Modifier: Shift held at press time flips the turn into "dry run" mode.
/// Uses NSEvent global monitors because Carbon RegisterEventHotKey does not report key-up.
final class HotkeyManager {
    /// Fired on hotkey press. `dryRun = true` when Shift was held alongside Option.
    var onPress: ((_ dryRun: Bool) -> Void)?
    var onRelease: (() -> Void)?

    /// When true, a tap toggles recording on/off instead of hold-to-talk.
    var toggleMode: Bool = false

    private var globalMonitor: Any?
    private var localMonitor: Any?
    /// `isDown` tracks hold mode. `isToggledOn` tracks toggle mode.
    private var isDown = false
    private var isToggledOn = false
    private var pressDryRun = false

    /// keyCode 49 = Space. Required flags: option.
    private var keyCode: UInt16 = 49
    private var requiredFlags: NSEvent.ModifierFlags = [.option]

    /// Update the hotkey binding at runtime.
    func bind(keyCode: UInt16, flags: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.requiredFlags = flags
    }

    func register() {
        unregister()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            self?.handle(event: event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            self?.handle(event: event)
            return event
        }
    }

    func unregister() {
        if let m = globalMonitor { NSEvent.removeMonitor(m) }
        if let m = localMonitor { NSEvent.removeMonitor(m) }
        globalMonitor = nil
        localMonitor = nil
        isDown = false
    }

    private func handle(event: NSEvent) {
        let hasModifier = event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(requiredFlags)

        switch event.type {
        case .keyDown where event.keyCode == keyCode && hasModifier && !event.isARepeat:
            let dryRun = event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.shift)
            if toggleMode {
                if isToggledOn {
                    isToggledOn = false
                    onRelease?()
                } else {
                    isToggledOn = true
                    pressDryRun = dryRun
                    onPress?(pressDryRun)
                }
            } else {
                guard !isDown else { return }
                isDown = true
                pressDryRun = dryRun
                onPress?(pressDryRun)
            }
        case .keyUp where event.keyCode == keyCode:
            guard !toggleMode, isDown else { return }
            isDown = false
            onRelease?()
        case .flagsChanged where !toggleMode:
            // In hold mode: if the user releases Option before Space, treat as release.
            if isDown && !hasModifier {
                isDown = false
                onRelease?()
            }
        default:
            break
        }
    }
}
