// Generates the 1024x1024 app icon on macOS (used by CI when the PNG
// is not present in the repository). Run: swift scripts/generate_icon.swift
import AppKit

let size = NSSize(width: 1024, height: 1024)
let image = NSImage(size: size)
image.lockFocus()

// Background: deep navy to red-pink diagonal gradient
let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.05, green: 0.06, blue: 0.14, alpha: 1),
    NSColor(calibratedRed: 0.55, green: 0.05, blue: 0.25, alpha: 1),
    NSColor(calibratedRed: 0.98, green: 0.15, blue: 0.30, alpha: 1)
])!
gradient.draw(in: NSRect(origin: .zero, size: size), angle: -45)

// White download arrow
NSColor.white.setStroke()
NSColor.white.setFill()
let arrow = NSBezierPath()
arrow.lineWidth = 72
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
// Shaft
arrow.move(to: NSPoint(x: 512, y: 760))
arrow.line(to: NSPoint(x: 512, y: 420))
// Head
arrow.move(to: NSPoint(x: 330, y: 560))
arrow.line(to: NSPoint(x: 512, y: 390))
arrow.line(to: NSPoint(x: 694, y: 560))
arrow.stroke()

// Tray
let tray = NSBezierPath()
tray.lineWidth = 72
tray.lineCapStyle = .round
tray.move(to: NSPoint(x: 300, y: 300))
tray.line(to: NSPoint(x: 300, y: 220))
tray.line(to: NSPoint(x: 724, y: 220))
tray.line(to: NSPoint(x: 724, y: 300))
tray.stroke()

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("Could not render icon PNG")
}

let path = "NazzelhaPro/Assets.xcassets/AppIcon.appiconset/AppIcon1024.png"
try png.write(to: URL(fileURLWithPath: path))
print("Wrote \(path) (\(png.count) bytes)")
