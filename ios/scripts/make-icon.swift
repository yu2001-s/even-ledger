// Renders the 1024×1024 app icon: two balanced bars ("="), white over amber,
// on a graphite gradient (#2C2C30 top left, #111113 bottom right), matching
// the app's dark theme. Run from ios/:
//   swift scripts/make-icon.swift Even/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let output = CommandLine.arguments.dropFirst().first ?? "AppIcon.png"
let space = CGColorSpace(name: CGColorSpace.displayP3)!
// Opaque: App Store icons may not have an alpha channel.
let context = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
let s = CGFloat(size)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

// Background: graphite at the top left to near-black at the bottom right.
func hex(_ value: UInt32) -> CGColor {
    color(CGFloat((value >> 16) & 0xFF) / 255, CGFloat((value >> 8) & 0xFF) / 255, CGFloat(value & 0xFF) / 255)
}
let background = CGGradient(
    colorsSpace: space, colors: [hex(0x2C2C30), hex(0x111113)] as CFArray, locations: [0, 1])!
context.drawLinearGradient(background, start: CGPoint(x: 0, y: s), end: CGPoint(x: s, y: 0), options: [])

// The two bars.
let barWidth = s * 0.52
let barHeight = s * 0.125
let gap = s * 0.115
let x = (s - barWidth) / 2
let totalHeight = barHeight * 2 + gap
let bottomY = (s - totalHeight) / 2
context.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.045, color: color(0, 0, 0, 0.45))
// Core Graphics' origin is the bottom left: index 0 is the bottom bar.
for (index, fill) in [hex(0xF9BA2B), hex(0xF5F5F7)].enumerated() {
    let y = bottomY + CGFloat(index) * (barHeight + gap)
    let rect = CGRect(x: x, y: y, width: barWidth, height: barHeight)
    let path = CGPath(roundedRect: rect, cornerWidth: barHeight / 2, cornerHeight: barHeight / 2, transform: nil)
    context.addPath(path)
    context.setFillColor(fill)
    context.fillPath()
}

let image = context.makeImage()!
let url = URL(fileURLWithPath: output)
let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Could not write \(output)") }
print("Wrote \(output)")
