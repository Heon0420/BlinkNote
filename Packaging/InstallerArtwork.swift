import AppKit

let size = NSSize(width: 620, height: 340)
let image = NSImage(size: size, flipped: false) { rect in
    NSColor(srgbRed: 0.95, green: 0.97, blue: 1, alpha: 1).setFill()
    rect.fill()
    let instruction = NSAttributedString(string: "Drag BlinkNote to Applications.", attributes: [
        .font: NSFont.systemFont(ofSize: 24, weight: .semibold),
        .foregroundColor: NSColor(srgbRed: 0.10, green: 0.16, blue: 0.27, alpha: 1)
    ])
    instruction.draw(at: NSPoint(x: (rect.width - instruction.size().width) / 2, y: 252))

    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 283, y: 155))
    arrow.line(to: NSPoint(x: 337, y: 155))
    arrow.move(to: NSPoint(x: 325, y: 166))
    arrow.line(to: NSPoint(x: 337, y: 155))
    arrow.line(to: NSPoint(x: 325, y: 144))
    arrow.lineWidth = 3
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    NSColor(srgbRed: 0.27, green: 0.41, blue: 0.64, alpha: 1).setStroke()
    arrow.stroke()
    return true
}
let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
