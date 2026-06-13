import AppKit
import CoreGraphics
import ScreenCaptureKit

/// Grabs a PNG screenshot of the frontmost app's focused window and returns it
/// base64-encoded for sending as a Claude vision content block.
///
/// Uses ScreenCaptureKit (the deprecated CGWindowListCreateImage triggers
/// macOS Sequoia's recurring Screen Recording nags). Requires "Screen Recording"
/// permission; we fall back to nil gracefully.
enum ScreenshotCapture {

    /// Full pipeline: grab focused window → downscale → PNG → base64.
    /// Returns nil if no window is readable or permission is missing.
    ///
    /// Async on purpose: SCShareableContent enumeration + the capture itself
    /// are IPC round trips that routinely take 100 ms–1 s. The hotkey path
    /// (AppState.handleHotkeyPressed) runs this concurrently and merges the
    /// result into the captured context, so the main actor — and the
    /// microphone start — is never blocked on it.
    static func focusedWindowBase64(maxDimension: CGFloat = 1280) async -> String? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let windowID = frontmostWindowID(for: pid)
        guard let cg = await captureImage(windowID: windowID) else { return nil }
        let resized = downscale(cg, maxDimension: maxDimension) ?? cg
        guard let png = pngData(from: resized) else { return nil }
        return png.base64EncodedString()
    }

    // MARK: - ScreenCaptureKit

    /// Captures the given window via SCScreenshotManager, falling back to the
    /// main display when the window can't be matched in shareable content.
    private static func captureImage(windowID: CGWindowID?) async -> CGImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(
                false, onScreenWindowsOnly: true)

            let config = SCStreamConfiguration()
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true

            let filter: SCContentFilter
            if let windowID, let window = content.windows.first(where: { $0.windowID == windowID }) {
                filter = SCContentFilter(desktopIndependentWindow: window)
            } else if let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() })
                        ?? content.displays.first {
                filter = SCContentFilter(display: display, excludingWindows: [])
            } else {
                return nil
            }

            // Capture at native pixel resolution (the old path used .bestResolution);
            // the downscale step below caps the final size anyway.
            let scale = CGFloat(filter.pointPixelScale)
            config.width = max(1, Int(filter.contentRect.width * scale))
            config.height = max(1, Int(filter.contentRect.height * scale))

            return try await SCScreenshotManager.captureImage(
                contentFilter: filter, configuration: config)
        } catch {
            // Most commonly: Screen Recording permission missing/revoked.
            return nil
        }
    }

    // MARK: - Internals

    private static func frontmostWindowID(for pid: pid_t) -> CGWindowID? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let info = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        // Top-most window belonging to our target pid, on the normal window layer (0).
        for entry in info {
            guard let wpid = entry[kCGWindowOwnerPID as String] as? pid_t, wpid == pid,
                  let layer = entry[kCGWindowLayer as String] as? Int, layer == 0,
                  let wid = entry[kCGWindowNumber as String] as? CGWindowID else { continue }
            return wid
        }
        return nil
    }

    private static func downscale(_ image: CGImage, maxDimension: CGFloat) -> CGImage? {
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        let scale = min(1, maxDimension / max(w, h))
        if scale >= 1 { return image }
        let targetW = Int(w * scale)
        let targetH = Int(h * scale)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        return ctx.makeImage()
    }

    private static func pngData(from image: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(using: .png, properties: [:])
    }
}
