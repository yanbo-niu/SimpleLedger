// Renders the demo video's captions and title cards as PNG images with the
// system font (Homebrew's ffmpeg has no text drawing). Called by
// scripts/make_demo_video.py:  xcrun swift scripts/render_demo_text.swift spec.json
//
// spec.json: [{"file": "...png", "kind": "caption" | "card", "width": W, "height": H,
//              "lines": ["…"], "fontSize": N, "background": "111827"}]
import AppKit
import Foundation

struct Item: Decodable {
    let file: String
    let kind: String
    let width: Int
    let height: Int
    let lines: [String]
    let fontSize: Double
    let background: String?
}

func color(hex: String, alpha: CGFloat = 1) -> NSColor {
    let value = UInt32(hex.replacingOccurrences(of: "0x", with: "").replacingOccurrences(of: "#", with: ""), radix: 16) ?? 0
    return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                   blue: CGFloat(value & 0xFF) / 255, alpha: alpha)
}

func attributed(_ text: String, size: Double, weight: NSFont.Weight, color: NSColor) -> NSAttributedString {
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    return NSAttributedString(string: text, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight),
        .foregroundColor: color,
        .paragraphStyle: paragraph,
    ])
}

func render(_ item: Item) throws {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: item.width, pixelsHigh: item.height,
                                        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw CocoaError(.fileWriteUnknown) }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context
    let canvas = NSRect(x: 0, y: 0, width: item.width, height: item.height)
    NSColor.clear.setFill()
    canvas.fill()

    if item.kind == "caption" {
        // One line, white on a rounded translucent dark box, centred.
        let text = attributed(item.lines.first ?? "", size: item.fontSize, weight: .semibold, color: .white)
        let size = text.size()
        let padX = item.fontSize * 0.75, padY = item.fontSize * 0.38
        let box = NSRect(x: (CGFloat(item.width) - size.width) / 2 - padX, y: (CGFloat(item.height) - size.height) / 2 - padY,
                         width: size.width + padX * 2, height: size.height + padY * 2)
        NSColor(white: 0, alpha: 0.68).setFill()
        NSBezierPath(roundedRect: box, xRadius: box.height / 2.6, yRadius: box.height / 2.6).fill()
        text.draw(at: NSPoint(x: box.minX + padX, y: box.minY + padY))
    } else {
        // Title card: background, first line large and bold, the rest smaller.
        color(hex: item.background ?? "111827").setFill()
        canvas.fill()
        let maxWidth = CGFloat(item.width) * 0.84
        var blocks: [NSAttributedString] = []
        for (index, line) in item.lines.enumerated() {
            // Each line stays on one line: a line too wide gets a smaller font.
            var size = index == 0 ? item.fontSize : item.fontSize * 0.42
            func make() -> NSAttributedString {
                index == 0 ? attributed(line, size: size, weight: .bold, color: .white)
                    : attributed(line, size: size, weight: .regular, color: NSColor(white: 0.86, alpha: 1))
            }
            var text = make()
            while text.size().width > maxWidth, size > item.fontSize * 0.25 {
                size *= 0.95
                text = make()
            }
            blocks.append(text)
        }
        let rects = blocks.map { $0.boundingRect(with: NSSize(width: maxWidth, height: 10_000),
                                                 options: [.usesLineFragmentOrigin, .usesFontLeading]) }
        let gaps = rects.indices.map { $0 == 0 ? item.fontSize * 0.45 : item.fontSize * 0.22 }
        let total = rects.reduce(0) { $0 + $1.height } + gaps.dropLast().reduce(0, +)
        var top = (CGFloat(item.height) + total) / 2
        for (index, block) in blocks.enumerated() {
            let height = rects[index].height
            block.draw(with: NSRect(x: (CGFloat(item.width) - maxWidth) / 2, y: top - height, width: maxWidth, height: height),
                       options: [.usesLineFragmentOrigin, .usesFontLeading])
            top -= height + gaps[index]
        }
    }
    NSGraphicsContext.restoreGraphicsState()
    guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try png.write(to: URL(fileURLWithPath: item.file))
}

let spec = try JSONDecoder().decode([Item].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
for item in spec { try render(item) }
