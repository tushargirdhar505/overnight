// Draws the .dmg window background (660×400 points, at 1x and 2x): grainy paper, soft smoke,
// and an arrow from the app (left) to Applications (right).
// Run: swift design/make-dmg-background.swift Resources/dmg-background.png Resources/dmg-background@2x.png
import AppKit

let W: CGFloat = 660, H: CGFloat = 400

func render(scale: CGFloat, to path: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // Paper.
    ctx.setFillColor(NSColor(red: 0.937, green: 0.933, blue: 0.918, alpha: 1).cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))

    // Soft smoke blobs behind the two icons.
    let space = CGColorSpaceCreateDeviceRGB()
    for (x, y, r, a) in [(165.0, 210.0, 150.0, 0.10), (495.0, 210.0, 150.0, 0.07), (330.0, 330.0, 220.0, 0.05)] {
        let g = CGGradient(colorsSpace: space, colors: [NSColor(white: 0, alpha: a).cgColor, NSColor(white: 0, alpha: 0).cgColor] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(g, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: r, options: [])
    }

    // Grain.
    var rng = SystemRandomNumberGenerator()
    for _ in 0..<Int(9000 * scale) {
        let x = CGFloat.random(in: 0..<W, using: &rng), y = CGFloat.random(in: 0..<H, using: &rng)
        ctx.setFillColor(NSColor(white: 0, alpha: CGFloat.random(in: 0.015...0.06, using: &rng)).cgColor)
        ctx.fill(CGRect(x: x, y: y, width: 1 / scale, height: 1 / scale))
    }

    // Arrow from the app to Applications (icons sit at y = 200 from the top → 200 from the bottom here).
    let y: CGFloat = 400 - 200
    ctx.setStrokeColor(NSColor(white: 0.07, alpha: 0.75).cgColor)
    ctx.setLineWidth(3)
    ctx.setLineCap(.round)
    ctx.setLineDash(phase: 0, lengths: [2, 9])
    ctx.move(to: CGPoint(x: 258, y: y)); ctx.addLine(to: CGPoint(x: 392, y: y)); ctx.strokePath()
    ctx.setLineDash(phase: 0, lengths: [])
    ctx.move(to: CGPoint(x: 380, y: y + 11)); ctx.addLine(to: CGPoint(x: 396, y: y)); ctx.addLine(to: CGPoint(x: 380, y: y - 11)); ctx.strokePath()

    // Words.
    func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ alpha: CGFloat, _ y: CGFloat, kern: CGFloat = 0) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: NSColor(white: 0.07, alpha: alpha),
            .kern: kern,
        ]
        let str = NSAttributedString(string: s, attributes: attrs)
        str.draw(at: CGPoint(x: (W - str.size().width) / 2, y: y))
    }
    text("OVERNIGHT", 15, .heavy, 0.9, 400 - 58, kern: 3.5)
    text("Drag Overnight onto Applications to install it.", 13, .medium, 0.7, 70)
    text("Then open it from Applications.", 12, .regular, 0.45, 50)

    NSGraphicsContext.current = nil
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let args = CommandLine.arguments
render(scale: 1, to: args[1])
render(scale: 2, to: args[2])
print("wrote \(args[1]) and \(args[2])")
