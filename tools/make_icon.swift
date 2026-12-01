// Draws the app icon: a trackball inside its ring, on a dark tile (the menu bar icon, made solid).
// Usage: swift tools/make_icon.swift out.png   (1024 x 1024)
import AppKit

let size = 1024
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

// Tile
let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
context.saveGState()
context.addPath(tile)
context.clip()
context.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [color(0x2B2F36), color(0x0B0C0F)] as CFArray, locations: [0, 1])!,
                           start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
context.restoreGState()

let center = CGPoint(x: 512, y: 512)

// Ring: a knurled-looking band with a cool blue edge light.
context.setFillColor(color(0x3A3E46))
context.fillEllipse(in: CGRect(x: center.x - 300, y: center.y - 300, width: 600, height: 600))
context.setStrokeColor(color(0x0A84FF))
context.setLineWidth(18)
context.strokeEllipse(in: CGRect(x: center.x - 291, y: center.y - 291, width: 582, height: 582))
for i in 0..<72 {  // grip lines around the ring
    let a = CGFloat(i) / 72 * .pi * 2
    context.setStrokeColor(color(0xFFFFFF, 0.07))
    context.setLineWidth(6)
    context.move(to: CGPoint(x: center.x + cos(a) * 205, y: center.y + sin(a) * 205))
    context.addLine(to: CGPoint(x: center.x + cos(a) * 270, y: center.y + sin(a) * 270))
    context.strokePath()
}
// Recess around the ball
context.setFillColor(color(0x101216))
context.fillEllipse(in: CGRect(x: center.x - 200, y: center.y - 200, width: 400, height: 400))

// Ball: glossy black sphere with a soft highlight.
let ball = CGRect(x: center.x - 170, y: center.y - 170, width: 340, height: 340)
context.saveGState()
context.addEllipse(in: ball)
context.clip()
context.drawRadialGradient(CGGradient(colorsSpace: nil, colors: [color(0x6A707C), color(0x1B1D22), color(0x050607)] as CFArray,
                                      locations: [0, 0.55, 1])!,
                           startCenter: CGPoint(x: center.x - 60, y: center.y + 70), startRadius: 0,
                           endCenter: center, endRadius: 175, options: [])
context.restoreGState()
context.setFillColor(color(0xFFFFFF, 0.35))
context.fillEllipse(in: CGRect(x: center.x - 95, y: center.y + 55, width: 80, height: 50))

let image = context.makeImage()!
let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
try! data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
