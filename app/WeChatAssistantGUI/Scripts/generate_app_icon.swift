#!/usr/bin/swift
import AppKit
import CoreGraphics
import Foundation

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let appRoot = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let iconSet = appRoot
    .appendingPathComponent("Resources/Assets.xcassets/AppIcon.appiconset", isDirectory: true)
try FileManager.default.createDirectory(at: iconSet, withIntermediateDirectories: true)

let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let context = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fatalError("Unable to create icon context")
}

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 0xff) / 255,
        green: CGFloat((hex >> 8) & 0xff) / 255,
        blue: CGFloat(hex & 0xff) / 255,
        alpha: alpha
    )
}

context.setAllowsAntialiasing(true)
context.setShouldAntialias(true)

let backgroundRect = CGRect(x: 66, y: 66, width: 892, height: 892)
let backgroundPath = NSBezierPath(
    roundedRect: backgroundRect,
    xRadius: 214,
    yRadius: 214
).cgPath
context.saveGState()
context.addPath(backgroundPath)
context.clip()
let backgroundGradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(0x17A594), color(0x0A5551)] as CFArray,
    locations: [0, 1]
)!
context.drawLinearGradient(
    backgroundGradient,
    start: CGPoint(x: 190, y: 860),
    end: CGPoint(x: 830, y: 150),
    options: []
)
context.restoreGState()

context.saveGState()
context.addPath(backgroundPath)
context.setStrokeColor(color(0xFFFFFF, alpha: 0.20))
context.setLineWidth(8)
context.strokePath()
context.restoreGState()

let amberBubble = CGRect(x: 430, y: 356, width: 382, height: 312)
let amberPath = CGMutablePath()
amberPath.addPath(
    CGPath(
        roundedRect: amberBubble,
        cornerWidth: 86,
        cornerHeight: 86,
        transform: nil
    )
)
let amberTail = CGMutablePath()
amberTail.move(to: CGPoint(x: 520, y: 378))
amberTail.addLine(to: CGPoint(x: 470, y: 252))
amberTail.addLine(to: CGPoint(x: 622, y: 378))
amberTail.closeSubpath()
amberPath.addPath(amberTail)

context.saveGState()
context.setShadow(
    offset: CGSize(width: 0, height: -18),
    blur: 28,
    color: color(0x000000, alpha: 0.22)
)
context.setFillColor(color(0xFFB45C))
context.addPath(amberPath)
context.fillPath()
context.restoreGState()

context.setFillColor(color(0x0A5551, alpha: 0.78))
for centerX in [704.0, 774.0] {
    context.fillEllipse(
        in: CGRect(x: centerX - 18, y: 490, width: 36, height: 36)
    )
}

let creamBubble = CGRect(x: 194, y: 422, width: 472, height: 352)
let creamPath = CGMutablePath()
creamPath.addPath(
    CGPath(
        roundedRect: creamBubble,
        cornerWidth: 98,
        cornerHeight: 98,
        transform: nil
    )
)
let creamTail = CGMutablePath()
creamTail.move(to: CGPoint(x: 318, y: 444))
creamTail.addLine(to: CGPoint(x: 250, y: 308))
creamTail.addLine(to: CGPoint(x: 432, y: 444))
creamTail.closeSubpath()
creamPath.addPath(creamTail)

context.saveGState()
context.setShadow(
    offset: CGSize(width: 0, height: -14),
    blur: 22,
    color: color(0x000000, alpha: 0.18)
)
context.setFillColor(color(0xFFF7E8))
context.addPath(creamPath)
context.fillPath()
context.restoreGState()

context.setFillColor(color(0x0E6F66))
for centerX in [320.0, 430.0, 540.0] {
    context.fillEllipse(
        in: CGRect(x: centerX - 23, y: 566, width: 46, height: 46)
    )
}

let sparkleCenter = CGPoint(x: 764, y: 764)
let sparkle = CGMutablePath()
let outerRadius: CGFloat = 64
let innerRadius: CGFloat = 22
for index in 0..<8 {
    let radius = index.isMultiple(of: 2) ? outerRadius : innerRadius
    let angle = CGFloat(index) * .pi / 4 - .pi / 2
    let point = CGPoint(
        x: sparkleCenter.x + cos(angle) * radius,
        y: sparkleCenter.y + sin(angle) * radius
    )
    if index == 0 {
        sparkle.move(to: point)
    } else {
        sparkle.addLine(to: point)
    }
}
sparkle.closeSubpath()

context.saveGState()
context.setShadow(
    offset: CGSize(width: 0, height: -6),
    blur: 16,
    color: color(0x000000, alpha: 0.18)
)
context.setFillColor(color(0xFFE7A3))
context.addPath(sparkle)
context.fillPath()
context.restoreGState()

guard let image = context.makeImage() else {
    fatalError("Unable to render icon image")
}
let bitmap = NSBitmapImageRep(cgImage: image)
guard let png = bitmap.representation(using: .png, properties: [:]) else {
    fatalError("Unable to encode icon PNG")
}
let output = iconSet.appendingPathComponent("icon_512x512@2x.png")
try png.write(to: output)
print(output.path)
