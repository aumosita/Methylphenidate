import AppKit

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: swift generate_default_icon.swift <output-png-path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let size = NSSize(width: 1024, height: 1024)
let rect = NSRect(origin: .zero, size: size)

let image = NSImage(size: size)
image.lockFocus()

let backgroundGradient = NSGradient(
    colors: [
        NSColor(calibratedRed: 0.10, green: 0.16, blue: 0.26, alpha: 1.0),
        NSColor(calibratedRed: 0.04, green: 0.08, blue: 0.14, alpha: 1.0),
    ]
)
backgroundGradient?.draw(in: rect, angle: -90)

let capsuleRect = NSRect(x: 156, y: 326, width: 712, height: 372)
let capsulePath = NSBezierPath(roundedRect: capsuleRect, xRadius: 186, yRadius: 186)
NSColor(calibratedRed: 0.92, green: 0.95, blue: 1.0, alpha: 1.0).setFill()
capsulePath.fill()

let separatorRect = NSRect(x: 496, y: 326, width: 32, height: 372)
let separatorPath = NSBezierPath(roundedRect: separatorRect, xRadius: 16, yRadius: 16)
NSColor(calibratedRed: 0.35, green: 0.42, blue: 0.52, alpha: 1.0).setFill()
separatorPath.fill()

let text = "MPH"
let paragraphStyle = NSMutableParagraphStyle()
paragraphStyle.alignment = .center

let attributes: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 180, weight: .bold),
    .foregroundColor: NSColor(calibratedRed: 0.08, green: 0.12, blue: 0.20, alpha: 1.0),
    .paragraphStyle: paragraphStyle,
]

let attributedText = NSAttributedString(string: text, attributes: attributes)
let textRect = NSRect(x: 120, y: 420, width: 784, height: 210)
attributedText.draw(in: textRect)

image.unlockFocus()

guard
    let tiffData = image.tiffRepresentation,
    let bitmapRep = NSBitmapImageRep(data: tiffData),
    let pngData = bitmapRep.representation(using: .png, properties: [:])
else {
    fputs("Failed to render icon image.\n", stderr)
    exit(1)
}

do {
    try pngData.write(to: URL(fileURLWithPath: outputPath))
} catch {
    fputs("Failed to write icon: \(error.localizedDescription)\n", stderr)
    exit(1)
}
