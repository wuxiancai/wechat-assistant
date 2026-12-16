import AppKit
let image = NSImage(size: NSSize(width: 820, height: 200))
image.lockFocus()
NSColor.white.setFill()
NSRect(x: 0, y: 0, width: 820, height: 200).fill()
let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 42), .foregroundColor: NSColor.black]
("本地文字识别" as NSString).draw(at: NSPoint(x: 40, y: 118), withAttributes: attributes)
("CHECK 86753" as NSString).draw(at: NSPoint(x: 40, y: 34), withAttributes: attributes)
image.unlockFocus()
let pixels = NSBitmapImageRep(data: image.tiffRepresentation!)!
try pixels.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
