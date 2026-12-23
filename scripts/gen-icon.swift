// Generates assets/AppIcon-1024.png: a dark rounded plate with a gauge arc
// (the worker being watched) and an amber mark at its end (something waits
// for a person). Run from the project root: swift scripts/gen-icon.swift
import AppKit

let size = 1024
guard let context = CGContext(
    data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { fatalError("could not create CGContext") }

// Dark rounded plate on transparent background (macOS icon grid margins).
context.addPath(CGPath(roundedRect: CGRect(x: 64, y: 64, width: 896, height: 896),
                       cornerWidth: 200, cornerHeight: 200, transform: nil))
context.setFillColor(CGColor(red: 0.10, green: 0.13, blue: 0.19, alpha: 1))
context.fillPath()

let center = CGPoint(x: 512, y: 512)
let radius: CGFloat = 300
let light = CGColor(red: 0.90, green: 0.92, blue: 0.95, alpha: 1)
let amber = CGColor(red: 1.0, green: 0.70, blue: 0.20, alpha: 1)

// The arc, open at the upper right where the mark sits.
context.setStrokeColor(light)
context.setLineWidth(60)
context.setLineCap(.round)
context.addArc(center: center, radius: radius, startAngle: .pi * 0.42,
               endAngle: .pi * 0.08, clockwise: false)
context.strokePath()

// The mark.
let mark = CGPoint(x: center.x + cos(.pi / 4) * radius, y: center.y + sin(.pi / 4) * radius)
context.setFillColor(amber)
context.addArc(center: mark, radius: 78, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
context.fillPath()

// Three lines of a runbook in the middle.
context.setStrokeColor(light)
context.setLineWidth(44)
for (row, length) in [(0, 230), (1, 230), (2, 140)] as [(Int, CGFloat)] {
    let y = center.y + 100 - CGFloat(row) * 100
    context.move(to: CGPoint(x: center.x - 115, y: y))
    context.addLine(to: CGPoint(x: center.x - 115 + length, y: y))
    context.strokePath()
}

guard let image = context.makeImage(),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
else { fatalError("could not render image") }
let output = URL(fileURLWithPath: "assets/AppIcon-1024.png")
try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
try png.write(to: output)
print("wrote \(output.path)")
