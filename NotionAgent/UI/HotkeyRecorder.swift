import AppKit
import Carbon.HIToolbox
import SwiftUI

/// A click-to-rebind hotkey field. Displays the current combo; when clicked,
/// captures the next modifier+key combo the user presses. Esc cancels.
struct HotkeyRecorder: View {
    @Binding var keyCode: UInt16
    @Binding var flagsRaw: UInt

    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button(action: start) {
            Text(recording ? "Press a key with ⌘⌥⌃⇧…" : combo)
                .font(.system(.body, design: .monospaced))
                .foregroundStyle(recording ? .secondary : .primary)
                .frame(minWidth: 140)
        }
        .buttonStyle(.bordered)
        .onDisappear { stop() }
    }

    private var combo: String {
        Self.format(keyCode: keyCode, flags: NSEvent.ModifierFlags(rawValue: flagsRaw))
    }

    private func start() {
        guard !recording else { return }
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let flags = event.modifierFlags
                .intersection(.deviceIndependentFlagsMask)
                .subtracting(.capsLock)
            // Esc cancels.
            if event.keyCode == 53 {
                stop()
                return nil
            }
            // Require at least one modifier so we don't steal plain keys.
            guard !flags.isEmpty else { return event }
            keyCode = event.keyCode
            flagsRaw = flags.rawValue
            stop()
            return nil
        }
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        recording = false
    }

    /// Render as "⌥Space" / "⇧⌘K" etc.
    static func format(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> String {
        var out = ""
        if flags.contains(.control) { out += "⌃" }
        if flags.contains(.option)  { out += "⌥" }
        if flags.contains(.shift)   { out += "⇧" }
        if flags.contains(.command) { out += "⌘" }
        out += keyName(for: keyCode)
        return out
    }

    private static func keyName(for code: UInt16) -> String {
        switch code {
        case 49:  return "Space"
        case 36:  return "Return"
        case 48:  return "Tab"
        case 51:  return "Delete"
        case 53:  return "Esc"
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        default:
            // Fallback: use current keyboard layout to translate keyCode → character.
            let src = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
            guard let layoutDataPtr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else {
                return "Key \(code)"
            }
            let layoutData = Unmanaged<CFData>.fromOpaque(layoutDataPtr).takeUnretainedValue() as Data
            var chars = [UniChar](repeating: 0, count: 4)
            var length = 0
            var deadKeyState: UInt32 = 0
            _ = layoutData.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> OSStatus in
                let layoutPtr = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress!
                return UCKeyTranslate(
                    layoutPtr,
                    code,
                    UInt16(kUCKeyActionDisplay),
                    0,
                    UInt32(LMGetKbdType()),
                    UInt32(kUCKeyTranslateNoDeadKeysMask),
                    &deadKeyState,
                    4,
                    &length,
                    &chars
                )
            }
            let s = String(utf16CodeUnits: chars, count: length).uppercased()
            return s.isEmpty ? "Key \(code)" : s
        }
    }
}
