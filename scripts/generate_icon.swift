// Generates the أزهلني 1024x1024 app icon on macOS (CI).
import AppKit

let size = NSSize(width: 1024, height: 1024)
let image = NSImage(size: size)
image.lockFocus()

// Aurora gradient: deep violet -> magenta -> amber
let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.06, green: 0.03, blue: 0.19, alpha: 1),
    NSColor(calibratedRed: 0.35, green: 0.11, blue: 0.71, alpha: 1),
    NSColor(calibratedRed: 0.86, green: 0.15, blue: 0.46, alpha: 1),
    NSColor(calibratedRed: 0.96, green: 0.62, blue: 0.04, alpha: 1)
])!
gradient.draw(in: NSRect(origin: .zero, size: size), angle: -45)

// Glass rounded square
let glass = NSBezierPath(roundedRect: NSRect(x: 212, y: 212, width: 600, height: 600),
                         xRadius: 190, yRadius: 190)
NSColor.white.withAlphaComponent(0.15).setFill()
glass.fill()
NSColor.white.withAlphaComponent(0.45).setStroke()
glass.lineWidth = 6
glass.stroke()

// Download arrow (y flipped: AppKit origin is bottom-left)
NSColor.white.setStroke()
NSColor.white.setFill()
let arrow = NSBezierPath()
arrow.lineWidth = 84
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
arrow.move(to: NSPoint(x: 512, y: 694))
arrow.line(to: NSPoint(x: 512, y: 424))
arrow.move(to: NSPoint(x: 372, y: 538))
arrow.line(to: NSPoint(x: 512, y: 398))
arrow.line(to: NSPoint(x: 652, y: 538))
arrow.stroke()

// Tray
let tray = NSBezierPath()
tray.lineWidth = 64
tray.lineCapStyle = .round
tray.lineJoinStyle = .round
tray.move(to: NSPoint(x: 356, y: 334))
tray.line(to: NSPoint(x: 356, y: 282))
tray.line(to: NSPoint(x: 668, y: 282))
tray.line(to: NSPoint(x: 668, y: 334))
tray.stroke()

// Spark
NSColor(calibratedRed: 1.0, green: 0.84, blue: 0.35, alpha: 1).setFill()
let spark = NSBezierPath()
let cx: CGFloat = 742, cy: CGFloat = 742, r: CGFloat = 58
for i in 0..<8 {
    let angle = CGFloat.pi / 4 * CGFloat(i)
    let radius = i % 2 == 0 ? r : r * 0.36
    let point = NSPoint(x: cx + radius * cos(angle), y: cy + radius * sin(angle))
    if i == 0 { spark.move(to: point) } else { spark.line(to: point) }
}
spark.close()
spark.fill()

image.unlockFocus()

let iconDir = "NazzelhaPro/Assets.xcassets/AppIcon.appiconset"
try? FileManager.default.createDirectory(atPath: iconDir, withIntermediateDirectories: true)
guard let tiff = image.tiffRepresentation,
      let bitmap = NSBitmapImageRep(data: tiff),
      let png = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("icon render failed")
}
try! png.write(to: URL(fileURLWithPath: "\(iconDir)/AppIcon1024.png"))
print("Azhalni icon generated")
