import AppKit

let dst = URL(fileURLWithPath: "build/MicGo.iconset")
try FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
  for scale in [1, 2] {
    let px = points * scale
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    let box = NSBezierPath(
      roundedRect: NSRect(x: 93, y: 93, width: 838, height: 838), xRadius: 194, yRadius: 194)
    ctx.saveGState()
    ctx.setShadow(
      offset: CGSize(width: 0, height: -10), blur: 19,
      color: NSColor.black.withAlphaComponent(0.18).cgColor)
    NSColor.white.setFill()
    box.fill()
    ctx.restoreGState()
    NSGradient(starting: NSColor(white: 0.89, alpha: 1), ending: .white)!.draw(in: box, angle: 90)
    for (i, h) in [136, 298, 505, 242, 371, 186].enumerated() {
      let x = 186 + 114 * i
      let y = 512 - h / 2
      let r = NSBezierPath(
        roundedRect: NSRect(x: x, y: y, width: 82, height: h), xRadius: 41, yRadius: 41)
      if i == 2 || i == 3 || i == 4 {
        NSGradient(
          starting: NSColor(srgbRed: 0.06, green: 0.32, blue: 0.94, alpha: 1),
          ending: NSColor(srgbRed: 0.22, green: 0.75, blue: 1, alpha: 1))!.draw(in: r, angle: 90)
      } else {
        NSGradient(
          starting: NSColor(white: 0.07, alpha: 1), ending: NSColor(white: 0.22, alpha: 1))!.draw(
            in: r, angle: 90)
      }
    }
    NSGraphicsContext.restoreGraphicsState()
    let filename = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
    try rep.representation(using: .png, properties: [:])!.write(
      to: dst.appendingPathComponent(filename))
  }
}
