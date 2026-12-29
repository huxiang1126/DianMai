import AppKit
import CoreGraphics
import Metal

// Render the same Metal draw list offscreen. Test-only text, never attaches to the user session.
@main struct Preview {
  // 先有 0.35 秒屋里的底噪，再按固定的音节起伏说话。全是合成的数
  static func say(
    _ seed: Brush, _ first: WordBox, _ chars: [(String, CGRect)], until end: Double,
    level: Float = 0.038, frame: Bool = false
  ) -> Brush {
    var b = seed
    b.g = first
    b.thought = Thought()
    b.begin(first)
    b.open = 0
    b.set(.speaking, 0)
    b.live = true
    var shown = false
    for step in 1...max(1, Int(end / 0.07)) {
      let t = Double(step) * 0.07
      if t > 0.25 && !shown && !chars.isEmpty {
        shown = true
        var box = first
        box.tail = Array(chars.suffix(6))
        b.words(box.ending(at: chars.last!.1, from: first), total: chars.count, at: t)
      }
      b.hear(
        (0..<7).map { i in
          let at = t - Double(6 - i) * 0.01
          return at < 0.35 ? 0.002 : level * Float(0.8 + 0.2 * sin(at * 28))
        }, arrived: t)
      b.frame(t)
    }
    if frame { b.frame(end) }
    return b
  }
  static func main() throws {
    _ = NSApplication.shared
    let engine = InkEngine()
    let W = 920
    let H = 178
    let cfg = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: W * 2, height: H * 2, mipmapped: false)
    cfg.storageMode = .shared
    cfg.usage = [.renderTarget, .shaderRead]
    let screen = engine.device.makeTexture(descriptor: cfg)!
    let rect = CGRect(x: 0, y: 0, width: W, height: H)
    let phrase = "让声音像丝带一样，绕着麦克风飞一圈。"
    let font = NSFont(name: "PingFangSC-Regular", size: 32)!
    var box = WordBox(.init(x: 90, y: 88), edge: 853, em: 32, ink: .init(0.94, 0.94, 0.94))
    var chars = [(String, CGRect)]()
    for (i, c) in phrase.enumerated() {
      chars.append((String(c), CGRect(x: 90 + i * 32, y: 72, width: 32, height: 32)))
    }
    box.lay(chars)
    print("glyph positions", box.measured, "outline samples", box.points.count)
    var brush = Brush()
    brush.g = box
    brush.origin = box
    brush.sendable = true
    brush.open = 0
    brush.stop = 1.5
    brush.landed = 2.6
    brush.ready = 3.65
    let states: [(String, Brush.Phase, Double, Double)] = [
      ("breath", .speaking, 0, 1.46), ("band", .gathering, 1.5, 2.1), ("land", .landing, 2.6, 2.77),
      ("circle", .ready, 3.65, 4.4), ("half", .half, 5, 5.56), ("send", .sending, 6, 6.52),
      ("short", .speaking, 0, 1.43), ("follow", .speaking, 0, 1.48),
      ("light", .speaking, 0, 1.48), ("regular", .speaking, 0, 1.48), ("rich", .speaking, 0, 1.48),
      ("iris", .speaking, 0, 1.48), ("amber", .speaking, 0, 1.48),
      ("falloff", .sending, 6, 7.49), ("early", .sending, 6, 6.22), ("middle", .sending, 6, 7.1),
      ("late", .sending, 6, 7.84),
      ("quiet", .ready, 3.65, 12.9), ("third", .undo, 7, 7.32), ("expired", .fade, 45, 45.8),
    ]
    for (name, phase, start, t) in states {
      let hasText = !["breath", "band", "expired", "third"].contains(name)
      let displayed = name == "short" ? String(phrase.prefix(4)) : phrase
      let modes: [String: Density] = ["light": .light, "regular": .regular, "rich": .rich]
      brush.density = modes[name] ?? .regular
      brush.palette =
        modes[name] != nil || name == "iris" ? .iris : name == "amber" ? .amber : .tide
      let speaking = phase == .speaking || name == "band"
      if speaking {
        var first = WordBox(.init(x: 90, y: 88), edge: 853, em: 32, ink: box.ink)
        first.viewport = CGRect(x: 90, y: 70, width: 763, height: 40)
        brush = say(
          brush, first, hasText ? Array(chars.prefix(displayed.count)) : [],
          until: phase == .speaking ? t : start)
        if hasText {
          precondition(abs(brush.origin.origin.x - Double(displayed.count * 32 + 90)) < 0.01)
        }
      } else {
        brush.g = box
        brush.origin = box
      }
      brush.hearEnd = 13.65
      brush.set(phase, start)
      brush.commands = hasText && phase != .landing && phase != .speaking
      if name == "third" {
        brush.snapAt = start
        brush.snapFraction = 0.52
      }
      brush.frame(t)
      precondition(brush.marks.allSatisfy { $0.style == .zero && $0.rect.z < 1.85 })
      if speaking && hasText {
        // 颗粒在末尾三个字的笔画里出生，往下一个字的位置走，不越过输入框右边
        let end = Float(brush.origin.origin.x)
        let inside = brush.marks.filter { $0.rect.x < end && abs($0.rect.y - 88) < 16 }.count
        let ahead = brush.marks.filter { $0.rect.x >= end }.count
        print("in glyphs", inside, "ahead", ahead)
        precondition(inside > 20 && (ahead > 20 || end > 760))
        precondition(brush.marks.allSatisfy { $0.rect.x < 853 })
        // 一次跳很多字时，最早的几粒留在原处散完，不追光标
        let behind = brush.marks.filter { $0.rect.x < end - 180 }.count
        precondition(behind * 12 < brush.marks.count)
      }
      if name == "quiet" { precondition(brush.marks.count < 51) }
      if name == "expired" { precondition(brush.marks.isEmpty) }
      if name == "half" { precondition(brush.marks.count > 120) }
      if name == "circle" { precondition(brush.marks.count < 75) }
      if phase == .sending {
        precondition(brush.marks.allSatisfy { CGFloat($0.rect.x - $0.rect.z) > chars.last!.1.maxX })
      }
      engine.render(brush.marks, bounds: rect, into: screen)
      var pixels = [UInt8](repeating: 0, count: W * H * 16)
      screen.getBytes(
        &pixels, bytesPerRow: W * 8, from: MTLRegionMake2D(0, 0, W * 2, H * 2), mipmapLevel: 0)
      let nonEmpty = pixels.indices.filter { $0 % 4 == 3 && pixels[$0] > 10 }.count
      if name != "expired" { precondition(nonEmpty > 0 && nonEmpty < 18000) }
      print(name, nonEmpty)
      let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: W * 2, pixelsHigh: H * 2, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
      bitmap.size = rect.size
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
      let ctx = NSGraphicsContext.current!.cgContext
      NSColor(white: 0.06, alpha: 1).setFill()
      ctx.fill(rect)
      if hasText {
        let line = CTLineCreateWithAttributedString(
          NSAttributedString(
            string: displayed, attributes: [.foregroundColor: NSColor.white, .font: font]))
        ctx.textPosition = CGPoint(x: 90, y: 78.5)
        CTLineDraw(line, ctx)
      }
      let img = CGImage(
        width: W * 2, height: H * 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 8,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: [
          .byteOrder32Little, .init(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue),
        ], provider: CGDataProvider(data: Data(pixels) as CFData)!, decode: nil,
        shouldInterpolate: true, intent: .defaultIntent)!
      ctx.draw(img, in: rect)
      NSGraphicsContext.restoreGraphicsState()
      try bitmap.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: "build/views/" + name + ".png"))
    }
    brush.set(.ready, 3.65)
    brush.sendable = false
    brush.commands = false
    brush.frame(4.8)
    precondition(brush.marks.isEmpty)
    brush.hearEnd = 14.8
    brush.commands = true
    brush.frame(4.8)
    precondition(brush.marks.count == 28)
    // Same text, position and time. Only the incoming peak amplitude changes.
    for mode in Density.allCases {
      var previous = 0.0
      for level: Float in [0.001, 0.009, 0.038, 0.15] {
        var seed = Brush()
        seed.density = mode
        let b = say(seed, box, Array(chars.prefix(6)), until: 1.48, level: level, frame: true)
        let mass = b.marks.reduce(0.0) { $0 + Double($1.ink.w) }
        let height = b.marks.reduce(0.0) { $0 + Double($1.ink.w) * Double(88 - $1.rect.y) } / mass
        precondition(mass > previous)
        print(
          mode.rawValue, "amplitude", level, "grains", b.marks.count, "weighted height",
          Int(height), "alpha sum", Int(mass))
        previous = mass
      }
    }
    let emoji = "先说🧑🏽‍💻  "
    let last = WordBox.lastPrinted(emoji, in: NSRange(location: 0, length: emoji.utf16.count))!
    precondition((emoji as NSString).substring(with: last) == "🧑🏽‍💻")
    var row = box
    row.viewport = CGRect(x: 65, y: 70, width: 600, height: 130)
    let secondRow = row.ending(at: .init(x: 65, y: 119, width: 32, height: 32), from: row)
    brush.track(secondRow)
    precondition(
      brush.origin.origin.x == 97 && brush.origin.left == 65 && brush.origin.origin.y == 135)
    precondition(Palette.ink.colors(box.ink).allSatisfy { $0 == box.ink })
    brush.sendable = true
    brush.set(.sending, 25)
    brush.held = 25.7
    brush.commands = false
    brush.frame(25.8)
    let mark = brush.marks.first!
    brush.frame(27)
    precondition(mark.rect == brush.marks.first!.rect && mark.ink == brush.marks.first!.ink)
    var previousCount = 0
    for density in Density.allCases {
      brush.density = density
      brush.held = nil
      brush.frame(25.08)
      precondition(brush.marks.count > previousCount)
      previousCount = brush.marks.count
      var mass = Float.infinity
      var ext = Float.infinity
      for i in 0...72 {
        brush.held = nil
        brush.frame(25 + Double(i) / 30)
        precondition(brush.marks.allSatisfy { $0.style == .zero && $0.rect.z < 1.85 })
        precondition(brush.marks.allSatisfy { CGFloat($0.rect.x - $0.rect.z) > chars.last!.1.maxX })
        let newMass = brush.marks.reduce(Float(0)) { $0 + $1.ink.w }
        precondition(newMass <= mass + 0.00001)
        mass = newMass
        let range = brush.marks.map { abs($0.rect.x - Float(brush.g.cloudOrigin.x)) }.max() ?? 0
        precondition(range <= ext + 5)
        ext = range
      }
      precondition(brush.marks.isEmpty)
      print(
        density.rawValue, previousCount,
        "particles near start, 73 frames, particles only, total opacity monotonically decreases to 0"
      )
    }
    brush.g = secondRow
    brush.g.edge = 103
    brush.g.lastGlyph = CGRect(x: 65, y: 119, width: 32, height: 32)
    precondition(brush.g.cloudOrigin.y > brush.g.lastGlyph!.maxY)
    print("right edge falls below the line")
    print("grapheme / second row / ink / held / no circle without send permission OK")
  }
}
