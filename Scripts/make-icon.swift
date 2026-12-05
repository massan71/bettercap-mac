// Genera Resources/AppIcon.icns: swift Scripts/make-icon.swift
import AppKit

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let cs = CGColorSpaceCreateDeviceRGB()

    // macOS squircle-ish tile with margin
    let inset = s * 0.1
    let tile = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let path = CGPath(roundedRect: tile, cornerWidth: tile.width * 0.225, cornerHeight: tile.width * 0.225, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    ctx.addPath(path); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    let bg = CGGradient(colorsSpace: cs, colors: [
        NSColor(srgbRed: 0.04, green: 0.10, blue: 0.14, alpha: 1).cgColor,
        NSColor(srgbRed: 0.02, green: 0.04, blue: 0.07, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])

    let c = CGPoint(x: tile.midX, y: tile.midY)
    let R = tile.width * 0.38
    let green = NSColor(srgbRed: 0.18, green: 0.95, blue: 0.62, alpha: 1)

    // sweep
    let steps = 60
    for i in 0..<steps {
        let a0 = CGFloat.pi * 0.25 + CGFloat(i) * (CGFloat.pi * 0.55 / CGFloat(steps))
        let a1 = a0 + CGFloat.pi * 0.55 / CGFloat(steps) + 0.002
        ctx.move(to: c)
        ctx.addArc(center: c, radius: R, startAngle: a0, endAngle: a1, clockwise: false)
        ctx.closePath()
        ctx.setFillColor(green.withAlphaComponent(0.45 * CGFloat(i) / CGFloat(steps)).cgColor)
        ctx.fillPath()
    }
    // rings
    for k in 1...3 {
        ctx.addEllipse(in: CGRect(x: c.x - R * CGFloat(k) / 3, y: c.y - R * CGFloat(k) / 3,
                                  width: 2 * R * CGFloat(k) / 3, height: 2 * R * CGFloat(k) / 3))
        ctx.setStrokeColor(green.withAlphaComponent(k == 3 ? 0.75 : 0.35).cgColor)
        ctx.setLineWidth(s * (k == 3 ? 0.012 : 0.007))
        ctx.strokePath()
    }
    // crosshair
    ctx.setStrokeColor(green.withAlphaComponent(0.25).cgColor)
    ctx.setLineWidth(s * 0.005)
    ctx.move(to: CGPoint(x: c.x - R, y: c.y)); ctx.addLine(to: CGPoint(x: c.x + R, y: c.y))
    ctx.move(to: CGPoint(x: c.x, y: c.y - R)); ctx.addLine(to: CGPoint(x: c.x, y: c.y + R))
    ctx.strokePath()
    // leading edge of the sweep
    let lead = CGFloat.pi * 0.8
    ctx.setStrokeColor(green.cgColor); ctx.setLineWidth(s * 0.012); ctx.setLineCap(.round)
    ctx.move(to: c); ctx.addLine(to: CGPoint(x: c.x + cos(lead) * R, y: c.y + sin(lead) * R)); ctx.strokePath()

    // network nodes (blips) connected like a LAN
    let nodes: [(CGFloat, CGFloat, CGFloat)] = [(-0.55, 0.45, 1.0), (-0.2, 0.75, 0.8), (0.5, 0.35, 0.55), (0.25, -0.55, 0.45), (-0.6, -0.3, 0.5)]
    ctx.setStrokeColor(green.withAlphaComponent(0.35).cgColor); ctx.setLineWidth(s * 0.006)
    for n in nodes { ctx.move(to: c); ctx.addLine(to: CGPoint(x: c.x + n.0 * R, y: c.y + n.1 * R)) }
    ctx.strokePath()
    for n in nodes {
        let p = CGPoint(x: c.x + n.0 * R, y: c.y + n.1 * R)
        let r = s * 0.028
        let glow = CGGradient(colorsSpace: cs, colors: [green.withAlphaComponent(0.7 * n.2).cgColor, green.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: p, startRadius: 0, endCenter: p, endRadius: r * 3, options: [])
        ctx.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        ctx.setFillColor(green.withAlphaComponent(0.4 + 0.6 * n.2).cgColor); ctx.fillPath()
    }
    // centre
    let cr = s * 0.035
    ctx.addEllipse(in: CGRect(x: c.x - cr, y: c.y - cr, width: 2 * cr, height: 2 * cr))
    ctx.setFillColor(NSColor.white.cgColor); ctx.fillPath()

    // top gloss
    let gloss = CGGradient(colorsSpace: cs, colors: [NSColor.white.withAlphaComponent(0.10).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gloss, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.midY), options: [])
    ctx.restoreGState()

    ctx.addPath(path); ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.12).cgColor); ctx.setLineWidth(s * 0.004); ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let iconset = root.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try render(1024).write(to: root.appendingPathComponent("AppIcon.png"))
print("ok")
