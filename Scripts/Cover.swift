// Render the README cover from the original icon and the demo SwiftUI window.
// Run Scripts/build.sh and Scripts/preview.sh first.
import AppKit

let input = CommandLine.arguments.dropFirst().first ?? ".build"
let frame = NSRect(x: 0, y: 0, width: 1600, height: 800)
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1280, pixelsHigh: 640,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let context = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
context.imageInterpolation = .high
context.cgContext.scaleBy(x: 0.8, y: 0.8)

func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}
func label(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat, weight: NSFont.Weight,
           tint: NSColor, mono: Bool = false, spacing: CGFloat = 0) {
    let font = mono ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
                    : NSFont.systemFont(ofSize: size, weight: weight)
    (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes:
        [.font: font, .foregroundColor: tint, .kern: spacing])
}
let mint = color(0x9af4d8)
let center = NSPoint(x: 1160, y: 430)
NSGradient(colors: [color(0x0a1523), color(0x142e40), color(0x215257)])!.draw(in: frame, angle: 28)
for r in stride(from: 310, through: 1150, by: 87) {
    let radius = CGFloat(r)
    let circle = NSBezierPath(ovalIn: NSRect(x: center.x-radius, y: center.y-radius,
                                            width: radius*2, height: radius*2))
    color(0x9bf5df, 0.09).setStroke()
    circle.lineWidth = 1.5
    circle.stroke()
}
// Numbered tuning scale, with a single amber pointer.
for i in 0...160 {
    let x = CGFloat(i * 10)
    let major = i % 10 == 0
    let height: CGFloat = major ? 30 : (i % 5 == 0 ? 19 : 10)
    color(0xbbd5e1, major ? 0.56 : 0.34).setFill()
    NSRect(x: x, y: 0, width: 2, height: height).fill()
    if major && i > 0 && i < 160 {
        label(String(94 + i/10), x: x - (i < 60 ? 11 : 17), y: 38, size: 18,
              weight: .medium, tint: color(0xb4d2dc, 0.72), mono: true)
    }
}
color(0xff975b).setFill()
NSRect(x: 337, y: 0, width: 6, height: 60).fill()
NSImage(contentsOfFile: input + "/Radio.iconset/icon_256x256.png")!
    .draw(in: NSRect(x: 64, y: 540, width: 148, height: 148))
label("RTL-SDR  /  macOS", x: 228, y: 598, size: 26, weight: .semibold,
      tint: mint, mono: true, spacing: 1.5)
label("WaveDial", x: 72, y: 385, size: 112, weight: .bold, tint: .white, spacing: -4)
label("From FM to", x: 82, y: 299, size: 56, weight: .medium, tint: color(0xd8e8f1))
label("flight paths.", x: 82, y: 229, size: 56, weight: .medium, tint: mint)

let panel = NSRect(x: 622, y: 121, width: 910, height: 574)
let outline = NSBezierPath(roundedRect: panel, xRadius: 19, yRadius: 19)
NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowOffset = NSSize(width: 0, height: -20)
shadow.shadowBlurRadius = 42
shadow.shadowColor = color(0x020b14, 0.68)
shadow.set()
NSColor.black.setFill()
outline.fill()
NSGraphicsContext.restoreGraphicsState()
outline.addClip()
NSImage(contentsOfFile: input + "/desktop.png")!.draw(in: panel)
color(0xffffff, 0.58).setStroke()
outline.lineWidth = 2
outline.stroke()
NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: "docs/images/wavedial.png"))
