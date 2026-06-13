#!/usr/bin/env swift
//
// generate-icon.swift
// Renders the Notion Agent app icon with CoreGraphics and writes every size the
// macOS AppIcon set needs into NotionAgent/Resources/Assets.xcassets/AppIcon.appiconset/.
//
// Run from anywhere:  swift scripts/generate-icon.swift
//
// Design (1024pt reference canvas):
// - macOS squircle: content rounded-rect inset 100pt, corner radius 230pt
// - deep charcoal -> indigo vertical gradient background
// - white voice-waveform glyph (7 rounded bars; 5 at tiny sizes)
// - small page/document accent at lower right (dropped below 128px so small
//   sizes stay crisp)

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Paths

let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0], relativeTo: cwd).standardizedFileURL
let repoRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let outDir = repoRoot.appendingPathComponent(
    "NotionAgent/Resources/Assets.xcassets/AppIcon.appiconset", isDirectory: true)

// MARK: - Palette (sRGB)

let charcoalTop = (r: 0.135, g: 0.135, b: 0.175)   // deep charcoal
let indigoBottom = (r: 0.235, g: 0.215, b: 0.520)  // deep indigo

func color(_ c: (r: Double, g: Double, b: Double), alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: alpha)
}

// MARK: - Rendering

func renderIcon(pixels: Int) -> CGImage? {
    let scale = CGFloat(pixels) / 1024.0
    func pt(_ v: CGFloat) -> CGFloat { v * scale }

    guard let ctx = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)

    // --- Background squircle (rounded rect approximation of continuous corners)
    let inset = pt(100)
    let radius = pt(230)
    let bg = CGRect(x: inset, y: inset,
                    width: CGFloat(pixels) - 2 * inset,
                    height: CGFloat(pixels) - 2 * inset)
    let squircle = CGPath(roundedRect: bg, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    let gradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [color(charcoalTop), color(indigoBottom)] as CFArray,
        locations: [0.0, 1.0]
    )!
    // charcoal at the top, indigo at the bottom (CG origin is bottom-left)
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: bg.midX, y: bg.maxY),
        end: CGPoint(x: bg.midX, y: bg.minY),
        options: []
    )
    ctx.restoreGState()

    // --- Voice waveform: rounded white bars, symmetric heights, centered
    let tiny = pixels < 64
    let relHeights: [CGFloat] = tiny
        ? [0.45, 0.75, 1.00, 0.75, 0.45]
        : [0.32, 0.58, 0.82, 1.00, 0.82, 0.58, 0.32]
    let barW = pt(tiny ? 88 : 58)
    let gap = pt(tiny ? 64 : 46)
    let maxH = pt(tiny ? 440 : 400)
    let totalW = CGFloat(relHeights.count) * barW + CGFloat(relHeights.count - 1) * gap
    var x = (CGFloat(pixels) - totalW) / 2
    let cy = bg.midY

    ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
    for rel in relHeights {
        let h = max(maxH * rel, barW) // never shorter than a circle
        let bar = CGRect(x: x, y: cy - h / 2, width: barW, height: h)
        let capsule = CGPath(roundedRect: bar, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil)
        ctx.addPath(capsule)
        ctx.fillPath()
        x += barW + gap
    }

    // --- Page/document accent (only at >= 128px; muddy below that)
    if pixels >= 128 {
        let pw = pt(160), ph = pt(200)
        let px0 = pt(694), py0 = pt(184) // lower-right, clear of the bars
        let fold = pt(52)
        let r = pt(20)

        // Page outline with a cut top-right corner.
        let page = CGMutablePath()
        page.move(to: CGPoint(x: px0 + r, y: py0))
        page.addLine(to: CGPoint(x: px0 + pw - r, y: py0))
        page.addArc(tangent1End: CGPoint(x: px0 + pw, y: py0),
                    tangent2End: CGPoint(x: px0 + pw, y: py0 + r), radius: r)
        page.addLine(to: CGPoint(x: px0 + pw, y: py0 + ph - fold))
        page.addLine(to: CGPoint(x: px0 + pw - fold, y: py0 + ph))
        page.addLine(to: CGPoint(x: px0 + r, y: py0 + ph))
        page.addArc(tangent1End: CGPoint(x: px0, y: py0 + ph),
                    tangent2End: CGPoint(x: px0, y: py0 + ph - r), radius: r)
        page.addLine(to: CGPoint(x: px0, y: py0 + r))
        page.addArc(tangent1End: CGPoint(x: px0, y: py0),
                    tangent2End: CGPoint(x: px0 + r, y: py0), radius: r)
        page.closeSubpath()

        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.92))
        ctx.addPath(page)
        ctx.fillPath()

        // Folded corner flap.
        let flap = CGMutablePath()
        flap.move(to: CGPoint(x: px0 + pw - fold, y: py0 + ph))
        flap.addLine(to: CGPoint(x: px0 + pw - fold, y: py0 + ph - fold))
        flap.addLine(to: CGPoint(x: px0 + pw, y: py0 + ph - fold))
        flap.closeSubpath()
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.55))
        ctx.addPath(flap)
        ctx.fillPath()

        // Three short "text" lines in the background indigo.
        ctx.setFillColor(color(indigoBottom, alpha: 0.65))
        let lineH = pt(16)
        let lineX = px0 + pt(28)
        for (i, w) in [pt(78), pt(104), pt(62)].enumerated() {
            let ly = py0 + ph - fold - pt(48) - CGFloat(i) * pt(44)
            let line = CGRect(x: lineX, y: ly, width: w, height: lineH)
            ctx.addPath(CGPath(roundedRect: line, cornerWidth: lineH / 2, cornerHeight: lineH / 2, transform: nil))
            ctx.fillPath()
        }
    }

    return ctx.makeImage()
}

// MARK: - Output

struct IconSpec {
    let filename: String
    let size: Int   // point size ("16x16")
    let scale: Int  // 1 or 2
    var pixels: Int { size * scale }
}

let specs: [IconSpec] = [
    IconSpec(filename: "icon_16x16.png", size: 16, scale: 1),
    IconSpec(filename: "icon_16x16@2x.png", size: 16, scale: 2),
    IconSpec(filename: "icon_32x32.png", size: 32, scale: 1),
    IconSpec(filename: "icon_32x32@2x.png", size: 32, scale: 2),
    IconSpec(filename: "icon_128x128.png", size: 128, scale: 1),
    IconSpec(filename: "icon_128x128@2x.png", size: 128, scale: 2),
    IconSpec(filename: "icon_256x256.png", size: 256, scale: 1),
    IconSpec(filename: "icon_256x256@2x.png", size: 256, scale: 2),
    IconSpec(filename: "icon_512x512.png", size: 512, scale: 1),
    IconSpec(filename: "icon_512x512@2x.png", size: 512, scale: 2),
]

func writePNG(_ image: CGImage, to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "generate-icon", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "Cannot create PNG destination at \(url.path)"])
    }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "generate-icon", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "Failed to write \(url.path)"])
    }
}

do {
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

    for spec in specs {
        guard let image = renderIcon(pixels: spec.pixels) else {
            fputs("error: failed to render \(spec.pixels)px icon\n", stderr)
            exit(1)
        }
        let url = outDir.appendingPathComponent(spec.filename)
        try writePNG(image, to: url)
        print("wrote \(spec.filename) (\(spec.pixels)x\(spec.pixels))")
    }

    let images = specs.map { spec in
        """
            {
              "filename" : "\(spec.filename)",
              "idiom" : "mac",
              "scale" : "\(spec.scale)x",
              "size" : "\(spec.size)x\(spec.size)"
            }
        """
    }.joined(separator: ",\n")

    let contents = """
    {
      "images" : [
    \(images)
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }
    """
    try contents.write(to: outDir.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
    print("wrote Contents.json")
    print("done: \(outDir.path)")
} catch {
    fputs("error: \(error.localizedDescription)\n", stderr)
    exit(1)
}
