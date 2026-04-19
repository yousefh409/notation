import AppKit
import CoreGraphics

/// Grabs a PNG screenshot of the frontmost app's focused window and returns it
/// base64-encoded for sending as a Claude vision content block.
///
/// Requires "Screen Recording" permission (macOS). We fall back to nil gracefully.
enum ScreenshotCapture {

    /// Full pipeline: grab focused window → downscale → PNG → base64.
    /// Returns nil if no window is readable or permission is missing.
    static func focusedWindowBase64(maxDimension: CGFloat = 1280) -> String? {
        guard let cg = focusedWindowImage() else { return nil }
        let resized = downscale(cg, maxDimension: maxDimension) ?? cg
        guard let png = pngData(from: resized) else { return nil }
        return png.base64EncodedString()
    }

    /// Raw CGImage of the frontmost window (or nil).
    static func focusedWindowImage() -> CGImage? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        guard let windowID = frontmostWindowID(for: pid) else { return nil }

        return CGWindowListCreateImage(
            .null,
            .optionIncludingWindow,
            windowID,
            [.boundsIgnoreFraming, .bestResolution]
        )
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
