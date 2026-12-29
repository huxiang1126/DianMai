import AppKit
import Metal

struct Take: Codable {
  var text: String
  var bins: [Float]
  var events: [[Double]]
  var stop, total: Double
}

// Fixed input events for a visual comparison. Never opens an input device.
@main struct Plume {
  static func main() {
    _ = NSApplication.shared
    let W = 1440
    let H = 540
    let engine = InkEngine()
    let d = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: W, height: H, mipmapped: false)
    d.storageMode = .shared
    d.usage = [.renderTarget, .shaderRead]
    let surface = engine.device.makeTexture(descriptor: d)!
    let bounds = CGRect(x: 0, y: 0, width: 720, height: 270)
    let take = try! JSONDecoder().decode(
      Take.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/ribbon.json")))
    let phrase = take.text
    let font = NSFont(name: "PingFangSC-Regular", size: 28)!
    var b = Brush()
    b.palette = .amber
    b.density = .rich
    var last = 0
    var fed = 0
    var poll = 0.0
    var base = WordBox(.init(x: 65, y: 161), edge: 690, em: 28, ink: .init(repeating: 0.94))
    base.viewport = CGRect(x: 65, y: 121, width: 623, height: 68)
    b.g = base
    b.begin(base)
    b.set(.speaking, 0)
    b.live = true
    func box(_ i: Int) -> CGRect { CGRect(x: 65 + i * 28, y: 147, width: 28, height: 28) }
    let glyphs = phrase.enumerated().map { (String($1), box($0)) }
    let ct = CGContext(
      data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 4 * W,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue
        | CGImageAlphaInfo.premultipliedFirst.rawValue)!
    ct.scaleBy(x: 2, y: 2)
    var storage = [UInt8](repeating: 0, count: W * H * 4)
    for idx in 0..<Int(take.total * 60) {
      autoreleasepool {
        let t = Double(idx) / 60
        while Double(fed + 7) * 0.01 <= t && b.phase == .speaking {
          b.hear(Array(take.bins[fed..<fed + 7]), arrived: t)
          fed += 7
        }
        let n = Int(take.events.last(where: { $0[0] <= t })?[1] ?? 0)
        if t >= poll {  // 真机每 0.1 秒看一次输入框
          poll += 0.1
          if last != n {
            last = n
            var p = base
            p.tail = Array(glyphs[max(0, n - 6)..<n])
            b.words(p.ending(at: box(n - 1), from: base), total: n, at: t)
          }
        }
        if t >= take.stop && b.phase == .speaking {
          b.stop = t
          b.set(.gathering, t)
        }
        if n == glyphs.count && t > take.stop + 0.7 && b.phase == .gathering {
          b.g.lay(glyphs)
          b.landed = t
          b.ready = take.stop + 2.05
          b.sendable = true
          b.set(.landing, t)
        }
        if t >= take.stop + 2.05 && b.phase == .landing { b.set(.ready, t) }
        b.frame(t)
        ct.setFillColor(gray: 0.058, alpha: 1)
        ct.fill(bounds)
        ct.textPosition = .init(x: 65, y: 98.6)
        CTLineDraw(
          CTLineCreateWithAttributedString(
            NSAttributedString(
              string: String(phrase.prefix(n)),
              attributes: [.font: font, .foregroundColor: NSColor.white])), ct)
        engine.render(b.marks, bounds: bounds, into: surface)
        surface.getBytes(
          &storage, bytesPerRow: 4 * W, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0)
        let shot = CGImage(
          width: W, height: H, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4 * W,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: [
            .byteOrder32Little,
            CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue),
          ], provider: CGDataProvider(data: Data(storage) as CFData)!, decode: nil,
          shouldInterpolate: false, intent: .defaultIntent)!
        ct.draw(shot, in: bounds)
        _ = fwrite(ct.data!, 1, 4 * W * H, stdout)
      }
    }
  }
}
