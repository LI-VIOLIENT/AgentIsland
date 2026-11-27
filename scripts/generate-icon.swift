import AppKit
import Foundation

let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 else {
    fputs("Usage: swift generate-icon.swift <cindy.png> <out.iconset>\n", stderr)
    exit(1)
}

let mascotPath = args[0]
let iconsetDir = URL(fileURLWithPath: args[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

let mascotImage = NSImage(contentsOfFile: mascotPath)

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    let margin = s * 0.08
    let cardRect = NSRect(x: margin, y: margin, width: s - margin * 2, height: s - margin * 2)
    let cornerRadius = cardRect.width * 0.225
    let squircle = NSBezierPath(roundedRect: cardRect, xRadius: cornerRadius, yRadius: cornerRadius)

    // Obsidian background gradient
    let bgGradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.13, green: 0.14, blue: 0.18, alpha: 1.0),
        NSColor(calibratedRed: 0.05, green: 0.05, blue: 0.07, alpha: 1.0),
    ])
    bgGradient?.draw(in: squircle, angle: -90)

    // Subtle specular rim
    NSColor(calibratedWhite: 1.0, alpha: 0.16).setStroke()
    squircle.lineWidth = max(1, s * 0.014)
    squircle.stroke()

    // Top notch island pill silhouette
    let pillW = cardRect.width * 0.62
    let pillH = cardRect.height * 0.24
    let pillRect = NSRect(
        x: cardRect.midX - pillW / 2,
        y: cardRect.maxY - pillH - cardRect.height * 0.10,
        width: pillW,
        height: pillH
    )
    let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: pillH * 0.48, yRadius: pillH * 0.48)
    NSColor.black.setFill()
    pillPath.fill()
    NSColor(calibratedWhite: 1.0, alpha: 0.14).setStroke()
    pillPath.lineWidth = max(1, s * 0.01)
    pillPath.stroke()

    // Status accent dot inside right side of pill
    let dotSize = pillH * 0.34
    let dotRect = NSRect(
        x: pillRect.maxX - dotSize - pillH * 0.32,
        y: pillRect.midY - dotSize / 2,
        width: dotSize,
        height: dotSize
    )
    NSColor(calibratedRed: 0.0, green: 0.851, blue: 0.773, alpha: 1.0).setFill()
    NSBezierPath(ovalIn: dotRect).fill()

    // Center Cindy mascot sprite with eyes
    let mascotSize = cardRect.width * 0.48
    let mascotRect = NSRect(
        x: cardRect.midX - mascotSize / 2,
        y: cardRect.minY + cardRect.height * 0.12,
        width: mascotSize,
        height: mascotSize
    )
    if let mascotImage {
        mascotImage.draw(in: mascotRect, from: .zero, operation: .sourceOver, fraction: 1.0)
    }

    // Draw Cindy's eyes (normalized 16x16 coordinate space in flipped Y -> AppKit bottom-up)
    let unit = mascotSize / 16.0
    let eyeRx = 0.585 * unit
    let eyeRy = 0.98 * unit
    let eyeY = mascotRect.maxY - 9.50 * unit
    let leftX = mascotRect.minX + 6.71 * unit
    let rightX = mascotRect.minX + 9.30 * unit
    NSColor(calibratedRed: 0.420, green: 0.239, blue: 0.196, alpha: 1.0).setFill()
    NSBezierPath(ovalIn: NSRect(x: leftX - eyeRx, y: eyeY - eyeRy, width: eyeRx * 2, height: eyeRy * 2)).fill()
    NSBezierPath(ovalIn: NSRect(x: rightX - eyeRx, y: eyeY - eyeRy, width: eyeRx * 2, height: eyeRy * 2)).fill()

    _ = cg
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

for (filename, size) in specs {
    if let data = renderIcon(size: size) {
        try data.write(to: iconsetDir.appendingPathComponent(filename))
    }
}
