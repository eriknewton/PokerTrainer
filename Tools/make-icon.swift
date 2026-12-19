// Draws the app icon options from the approved palette. Usage: swift Tools/make-icon.swift <output folder>
// Writes icon-A.png, icon-B.png, icon-C.png (1024 square, opaque, square corners: iOS rounds them)
// and icon-options.png (the three side by side with home-screen rounding, for review).
import AppKit
import CoreGraphics

let side: CGFloat = 1024
func rgb(_ hex: Int) -> CGColor {
    CGColor(
        red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255,
        alpha: 1)
}
// The app's palette; must match Theme.swift in Sources/PokerUI.
let background = rgb(0x0D1420)
let surface = rgb(0x162033)
let border = rgb(0x2A3A56)
let indigo = rgb(0x8082D6)
let argentinian = rgb(0x50B6FE)
let dodger = rgb(0x2297FA)
let azure = rgb(0x7ED8FA)
let cardFace = rgb(0xF4F1EA)
let ink = rgb(0x0B1626)
let rail = rgb(0x070B12)

func makeContext() -> CGContext {
    let c = CGContext(
        data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.translateBy(x: 0, y: side)
    c.scaleBy(x: 1, y: -1)  // y grows downward, like the screen
    return c
}
func fillBackground(_ c: CGContext) {
    let colors = [surface, background] as CFArray
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors, locations: [0, 1])!
    c.drawLinearGradient(g, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: side), options: [])
}
/// A spade in a unit square (tip at the top), scaled to `rect`.
func spade(in rect: CGRect) -> CGPath {
    let p = CGMutablePath()
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
    }
    p.move(to: pt(0.5, 0.02))
    p.addCurve(to: pt(0.06, 0.56), control1: pt(0.40, 0.20), control2: pt(0.06, 0.36))
    p.addCurve(to: pt(0.46, 0.66), control1: pt(0.06, 0.80), control2: pt(0.36, 0.84))
    p.addCurve(to: pt(0.32, 0.98), control1: pt(0.45, 0.82), control2: pt(0.40, 0.92))
    p.addLine(to: pt(0.68, 0.98))
    p.addCurve(to: pt(0.54, 0.66), control1: pt(0.60, 0.92), control2: pt(0.55, 0.82))
    p.addCurve(to: pt(0.94, 0.56), control1: pt(0.64, 0.84), control2: pt(0.94, 0.80))
    p.addCurve(to: pt(0.5, 0.02), control1: pt(0.94, 0.36), control2: pt(0.60, 0.20))
    p.closeSubpath()
    return p
}
func roundedRect(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

/// A: the player's two cards, as they look at the table: a blue card back behind, a face card with a spade in front.
func drawA(_ c: CGContext) {
    fillBackground(c)
    let card = CGRect(x: -210, y: -295, width: 420, height: 590)
    c.saveGState()
    c.translateBy(x: 400, y: 520)
    c.rotate(by: -0.26)
    c.addPath(roundedRect(card, 56))
    c.setFillColor(dodger)
    c.fillPath()
    c.addPath(roundedRect(card.insetBy(dx: 30, dy: 30), 34))
    c.setStrokeColor(azure)
    c.setLineWidth(10)
    c.strokePath()
    c.restoreGState()
    c.saveGState()
    c.translateBy(x: 590, y: 530)
    c.rotate(by: 0.14)
    c.setShadow(
        offset: CGSize(width: -14, height: -18), blur: 50, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.45))
    c.addPath(roundedRect(card, 56))
    c.setFillColor(cardFace)
    c.fillPath()
    c.setShadow(offset: .zero, blur: 0, color: nil)
    c.addPath(roundedRect(card, 56))
    c.setStrokeColor(azure)
    c.setLineWidth(14)
    c.strokePath()
    c.addPath(spade(in: CGRect(x: -150, y: -175, width: 300, height: 330)))
    c.setFillColor(ink)
    c.fillPath()
    c.restoreGState()
}
/// B: the table from above: indigo felt, six seats, yours lit, the dealer button beside it.
func drawB(_ c: CGContext) {
    fillBackground(c)
    let felt = CGRect(x: 232, y: 152, width: 560, height: 720)
    c.addPath(roundedRect(felt.insetBy(dx: -26, dy: -26), 306))
    c.setFillColor(rail)
    c.fillPath()
    c.addPath(roundedRect(felt, 280))
    c.setFillColor(indigo)
    c.fillPath()
    let seats: [(CGFloat, CGFloat)] = [(512, 118), (838, 330), (838, 694), (512, 906), (186, 694), (186, 330)]
    for (i, s) in seats.enumerated() {
        let r: CGFloat = i == 3 ? 78 : 62
        c.addEllipse(in: CGRect(x: s.0 - r, y: s.1 - r, width: 2 * r, height: 2 * r))
        c.setFillColor(i == 3 ? azure : surface)
        c.fillPath()
        c.addEllipse(in: CGRect(x: s.0 - r, y: s.1 - r, width: 2 * r, height: 2 * r))
        c.setStrokeColor(i == 3 ? cardFace : border)
        c.setLineWidth(i == 3 ? 10 : 8)
        c.strokePath()
    }
    // Five board cards across the middle.
    for i in 0..<5 {
        let x = 300 + CGFloat(i) * 88
        c.addPath(roundedRect(CGRect(x: x, y: 458, width: 72, height: 104), 12))
        c.setFillColor(i < 3 ? cardFace : CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
        c.fillPath()
    }
    c.addEllipse(in: CGRect(x: 640, y: 740, width: 84, height: 84))
    c.setFillColor(cardFace)
    c.fillPath()
}
/// C: a single spade, nothing else.
func drawC(_ c: CGContext) {
    fillBackground(c)
    c.addEllipse(in: CGRect(x: 112, y: 112, width: 800, height: 800))
    c.setFillColor(surface)
    c.fillPath()
    c.addEllipse(in: CGRect(x: 112, y: 112, width: 800, height: 800))
    c.setStrokeColor(azure)
    c.setLineWidth(16)
    c.strokePath()
    c.addPath(spade(in: CGRect(x: 292, y: 262, width: 440, height: 480)))
    c.setFillColor(argentinian)
    c.fillPath()
}
func write(_ image: CGImage, _ path: String) {
    let rep = NSBitmapImageRep(cgImage: image)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
let folder = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
var images: [CGImage] = []
for (name, draw) in [("A", drawA), ("B", drawB), ("C", drawC)] as [(String, (CGContext) -> Void)] {
    let c = makeContext()
    draw(c)
    let image = c.makeImage()!
    images.append(image)
    write(image, "\(folder)/icon-\(name).png")
}
// Review sheet: each option at home-screen rounding on a neutral wallpaper.
let tile: CGFloat = 360
let gap: CGFloat = 60
let sheet = CGContext(
    data: nil, width: Int(3 * tile + 4 * gap), height: Int(tile + 2 * gap), bitsPerComponent: 8, bytesPerRow: 0,
    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
sheet.setFillColor(rgb(0x3B4252))
sheet.fill(CGRect(x: 0, y: 0, width: 3 * tile + 4 * gap, height: tile + 2 * gap))
for (i, image) in images.enumerated() {
    let r = CGRect(x: gap + CGFloat(i) * (tile + gap), y: gap, width: tile, height: tile)
    sheet.saveGState()
    sheet.addPath(roundedRect(r, tile * 0.225))
    sheet.clip()
    sheet.draw(image, in: r)
    sheet.restoreGState()
}
write(sheet.makeImage()!, "\(folder)/icon-options.png")
