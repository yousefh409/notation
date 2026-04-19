import AppKit

/// Start / end / error earcons. Uses the built-in macOS system sounds so there
/// are no resource files to ship. Respects the user's system-sound setting.
enum Earcons {
    static func start() { play("Pop") }
    static func stop()  { play("Tink") }
    static func error() { play("Basso") }

    private static func play(_ name: String) {
        DispatchQueue.main.async {
            NSSound(named: NSSound.Name(name))?.play()
        }
    }
}
