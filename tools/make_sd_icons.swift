// Draws the Stream Deck plugin's icons into StreamDeck/fr.oz-color.panelhub.sdPlugin/imgs.
// Run: swiftc tools/make_sd_icons.swift -o build/make_sd_icons && ./build/make_sd_icons
import AppKit

let out = "StreamDeck/fr.oz-color.panelhub.sdPlugin/imgs/"

func png(_ name: String, _ size: CGFloat, _ draw: (NSRect) -> Void) {
    for scale in [1, 2] {
        let px = Int(size) * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        draw(NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()
        let file = out + name + (scale == 2 ? "@2x" : "") + ".png"
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
    }
}

/// The menu bar mark: a ring band and a ball with a highlight.
func mark(_ r: NSRect, _ color: NSColor) {
    color.set()
    let ring = NSBezierPath(ovalIn: r.insetBy(dx: r.width * 0.03, dy: r.width * 0.03))
    ring.append(NSBezierPath(ovalIn: r.insetBy(dx: r.width * 0.17, dy: r.width * 0.17)))
    ring.windingRule = .evenOdd
    ring.fill()
    let ball = NSBezierPath(ovalIn: r.insetBy(dx: r.width * 0.26, dy: r.width * 0.26))
    ball.append(NSBezierPath(ovalIn: NSRect(x: r.minX + r.width * 0.36, y: r.minY + r.width * 0.53, width: r.width * 0.14, height: r.width * 0.11)))
    ball.windingRule = .evenOdd
    ball.fill()
}

func symbol(_ name: String, _ r: NSRect, _ color: NSColor, scale: CGFloat) {
    let cfg = NSImage.SymbolConfiguration(pointSize: r.width * scale, weight: .medium)
    guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { return }
    let tinted = NSImage(size: img.size, flipped: false) { b in
        img.draw(in: b); color.set(); b.fill(using: .sourceAtop); return true
    }
    let s = tinted.size
    tinted.draw(in: NSRect(x: r.midX - s.width / 2, y: r.midY - s.height / 2, width: s.width, height: s.height))
}

let keyBG = NSColor(red: 0.09, green: 0.10, blue: 0.11, alpha: 1), accent = NSColor(red: 0.04, green: 0.52, blue: 1, alpha: 1)

png("category", 28) { mark($0.insetBy(dx: 2, dy: 2), .white) }
png("plugin", 256) { r in
    keyBG.set(); NSBezierPath(roundedRect: r, xRadius: 48, yRadius: 48).fill()
    mark(r.insetBy(dx: 40, dy: 40), .white)
}
// action list icons (white, 20 pt) and key images (72 pt)
let actions = [("key", "button.programmable"), ("nudge", "plusminus"), ("dial", "dial.medium"), ("function", "slider.horizontal.3")]
for (name, sym) in actions {
    png(name, 20) { symbol(sym, $0, .white, scale: 0.8) }
    png(name + "State", 72) { r in
        keyBG.set(); r.fill()
        symbol(sym, NSRect(x: 0, y: 34, width: 72, height: 30), NSColor.white.withAlphaComponent(0.35), scale: 0.55)
    }
}
png("functionOn", 72) { r in
    accent.withAlphaComponent(0.85).set(); r.fill()
    symbol("slider.horizontal.3", NSRect(x: 0, y: 34, width: 72, height: 30), .white, scale: 0.55)
}
print("icons written to \(out)")
