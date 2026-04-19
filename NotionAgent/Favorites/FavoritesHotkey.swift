import AppKit

/// Monitors ⌥1…⌥5 globally and locally. Each press fires `onPress(slot, dryRun)`
/// and the matching key-up fires `onRelease(slot)`. Dry-run is signalled by
/// holding Shift alongside (⇧⌥N).
///
/// Slot 1-5 maps to the top-row number keys regardless of layout. On US QWERTY:
/// 1 = keyCode 18, 2 = 19, 3 = 20, 4 = 21, 5 = 23.
final class FavoritesHotkey {
    var onPress: ((_ slot: Int, _ dryRun: Bool) -> Void)?
    var onRelease: ((_ slot: Int) -> Void)?

    private static let slotKeyCodes: [UInt16: Int] = [
        18: 1, 19: 2, 20: 3, 21: 4, 23: 5,
    ]

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var activeSlot: Int?

    func register() {
        unregister()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            self?.handle(event: event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            self?.handle(event: event)
            return event
        }
    }

    func unregister() {
        if let m = globalMonitor { NSEvent.removeMonitor(m) }
        if let m = localMonitor { NSEvent.removeMonitor(m) }
        globalMonitor = nil
        localMonitor = nil
        activeSlot = nil
    }

    private func handle(event: NSEvent) {
        guard let slot = Self.slotKeyCodes[event.keyCode] else { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let hasOption = flags.contains(.option)

        switch event.type {
        case .keyDown where hasOption && !event.isARepeat:
            guard activeSlot == nil else { return }
            activeSlot = slot
            onPress?(slot, flags.contains(.shift))
        case .keyUp where activeSlot == slot:
            activeSlot = nil
            onRelease?(slot)
        default:
            break
        }
    }
}
