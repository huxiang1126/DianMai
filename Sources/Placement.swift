import AppKit
import ApplicationServices
import CoreText

// All geometry uses macOS accessibility coordinates (origin at top-left of primary screen).
struct WordBox {
  var origin: CGPoint
  var edge: CGFloat
  var em: CGFloat
  var period: CGPoint
  var radius: CGFloat
  var left: CGFloat
  var base: CGFloat
  var ink: SIMD3<Float>
  var points: [CGPoint] = []
  var measured = 0
  var hasColor = false
  var viewport: CGRect = .zero
  var lastGlyph: CGRect?
  // 收音时末尾几个字和各自的框
  var tail: [(String, CGRect)] = []
  // Park in white space. If a line ends flush right, drop below it.
  func outside(_ pos: CGPoint) -> CGPoint {
    let pad = em * 1.66
    if pos.x + pad + em * 2.2 > edge && !viewport.isEmpty {
      return .init(x: max(viewport.minX + pad, min(edge - em * 2.2, pos.x)), y: pos.y + 2.1 * em)
    }
    return .init(x: pos.x + pad, y: pos.y)
  }
  var cloudOrigin: CGPoint {
    if let lastGlyph { return outside(.init(x: lastGlyph.maxX, y: lastGlyph.midY)) }
    return outside(period)
  }
  static var primaryTop: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }
  static func flip(_ r: CGRect) -> CGRect {
    CGRect(x: r.minX, y: primaryTop - r.maxY, width: r.width, height: r.height)
  }
  static var defaultInk: SIMD3<Float> {
    NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      ? .init(0.92, 0.925, 0.93) : .init(0.07, 0.07, 0.08)
  }
  init(_ pos: CGPoint, edge: CGFloat, em: CGFloat = 14, ink: SIMD3<Float>? = nil) {
    self.origin = pos
    self.edge = edge
    self.em = em
    self.ink = ink ?? Self.defaultInk
    radius = 0.145 * em
    period = CGPoint(x: pos.x + 0.24 * em, y: pos.y + 0.25 * em)
    left = pos.x - 5 * em
    base = pos.y + 0.72 * em
  }
  var bounds: CGRect {
    let rows = points.map { $0.y }
    let x = min(
      origin.x, cloudOrigin.x - em * 2.5, left,
      points.map { $0.x }.min() ?? origin.x)
    let y = min(origin.y, period.y, rows.min() ?? origin.y)
    let right = max(
      origin.x + em * 9.6, cloudOrigin.x + em * 3, period.x + em * 2.1,
      points.map { $0.x }.max() ?? period.x)
    let bottom = max(origin.y, cloudOrigin.y, base, rows.max() ?? period.y)
    return CGRect(
      x: x - em * 1.3, y: y - em * 4.0, width: right - x + em * 3.2, height: bottom - y + em * 6.65
    ).integral
  }
  // Sample actual glyph outlines at 2x. A punctuation mark gets its own optical center.
  mutating func lay(_ glyphs: [(String, CGRect)]) {
    guard let (_, last) = glyphs.last else { return }
    lastGlyph = last
    measured = glyphs.count
    let line = glyphs.filter { abs($0.1.midY - last.midY) < max(2, last.height * 0.35) }
    left = line.map { $0.1.minX }.min() ?? last.minX
    if let c = glyphs.last(where: { $0.1.width >= $0.1.height * 0.63 }) {
      em = min(60, max(10, c.1.width))
    }
    origin = CGPoint(x: glyphs[0].1.minX, y: glyphs[0].1.midY)
    base = last.midY + em * 0.68
    radius = em * 0.143
    period = CGPoint(x: last.maxX + em * 0.32, y: last.midY + em * 0.25)
    let ft = NSFont(name: "PingFangSC-Regular", size: em) ?? .systemFont(ofSize: em)
    let size = Int(ceil(em * 4))
    var cache = [String: [CGPoint]]()
    for (index, pair) in glyphs.enumerated() {
      let (ch, b) = pair
      if cache[ch] == nil {
        let attr = NSAttributedString(
          string: ch, attributes: [.font: ft, .foregroundColor: NSColor.white])
        let text = CTLineCreateWithAttributedString(attr)
        var data = [UInt8](repeating: 0, count: size * size)
        var dots = [CGPoint]()
        data.withUnsafeMutableBytes { raw in
          guard
            let ctx = CGContext(
              data: raw.baseAddress, width: size, height: size, bitsPerComponent: 8,
              bytesPerRow: size, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
          else { return }
          ctx.scaleBy(x: 2, y: 2)
          ctx.textPosition = CGPoint(x: em * 0.32, y: em * 0.64)
          CTLineDraw(text, ctx)
          for i in 0..<(size * size) where raw[i] > 78 {
            dots.append(
              CGPoint(x: CGFloat(i % size) * 0.5 - em * 0.32, y: CGFloat(i / size) * 0.5 - em))
          }
        }
        cache[ch] = dots
      }
      let dots = (cache[ch] ?? []).map { CGPoint(x: $0.x + b.minX, y: $0.y + b.midY) }
      guard !dots.isEmpty else { continue }
      if index == glyphs.count - 1 && (ch == "。" || ch == ".") {
        let x = dots.map { $0.x }.reduce(0, +) / CGFloat(dots.count)
        let y = dots.map { $0.y }.reduce(0, +) / CGFloat(dots.count)
        period = CGPoint(x: x, y: y)
        radius = min(em * 0.19, max(em * 0.114, dots.map { hypot($0.x - x, $0.y - y) }.max() ?? 0))
      }
      for j in 0..<min(50, dots.count) { points.append(dots[(j * 173 + index * 13) % dots.count]) }
    }
  }
  static func editor(_ e: NSTextView, span: NSRange?) -> Self? {
    guard let win = e.window else { return nil }
    let rect = flip(win.convertToScreen(e.convert(e.visibleRect, to: nil)))
    var result = Self(
      CGPoint(x: rect.minX, y: rect.midY), edge: rect.maxX, em: e.font?.pointSize ?? 26)
    let start = span?.location ?? e.selectedRange().location
    let b = flip(
      e.firstRect(forCharacterRange: NSRange(location: start, length: 0), actualRange: nil))
    if b.height > 0 { result = Self(CGPoint(x: b.minX, y: b.midY), edge: rect.maxX, em: result.em) }
    if let span, NSMaxRange(span) <= e.string.utf16.count {
      var boxes = [(String, CGRect)]()
      (e.string as NSString).enumerateSubstrings(in: span, options: .byComposedCharacterSequences) {
        ch, r, _, _ in
        let box = flip(e.firstRect(forCharacterRange: r, actualRange: nil))
        if let ch, box.width > 0, box.intersects(rect) { boxes.append((ch, box)) }
      }
      result.lay(boxes)
    }
    result.viewport = rect
    return result
  }
}
extension Target {
  private func attribute(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
    var x: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, key as CFString, &x) == .success ? x : nil
  }
  private func ranged(_ e: AXUIElement, _ key: String, _ r: NSRange) -> CFTypeRef? {
    var cr = CFRange(location: r.location, length: r.length)
    var out: CFTypeRef?
    guard let v = AXValueCreate(.cfRange, &cr) else { return nil }
    return AXUIElementCopyParameterizedAttributeValue(e, key as CFString, v, &out) == .success
      ? out : nil
  }
  private func box(_ e: AXUIElement, _ range: NSRange) -> CGRect? {
    var b = CGRect.zero
    guard let x = ranged(e, kAXBoundsForRangeParameterizedAttribute, range),
      CFGetTypeID(x) == AXValueGetTypeID(),
      AXValueGetValue(x as! AXValue, .cgRect, &b), b.height > 0, b.height < 200, b.minX.isFinite,
      b.minY.isFinite
    else { return nil }
    return b
  }
  var frame: CGRect? {
    var p = CGPoint.zero
    var s = CGSize.zero
    guard let origin = attribute(field, kAXPositionAttribute),
      let size = attribute(field, kAXSizeAttribute),
      CFGetTypeID(origin) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
      AXValueGetValue(origin as! AXValue, .cgPoint, &p),
      AXValueGetValue(size as! AXValue, .cgSize, &s), s.width > 0, s.height > 0
    else { return nil }
    return CGRect(origin: p, size: s)
  }
  private func color(_ e: AXUIElement, _ offset: Int = 0) -> SIMD3<Float>? {
    guard
      let attr = ranged(
        e, kAXAttributedStringForRangeParameterizedAttribute, NSRange(location: offset, length: 1))
        as? NSAttributedString, attr.length > 0
    else { return nil }
    for (k, v) in attr.attributes(at: 0, effectiveRange: nil)
    where k.rawValue.localizedCaseInsensitiveContains("color")
      && !k.rawValue.localizedCaseInsensitiveContains("background")
    {
      var color = v as? NSColor
      if color == nil, CFGetTypeID(v as CFTypeRef) == CGColor.typeID {
        color = NSColor(cgColor: v as! CGColor)
      }
      if let c = color?.usingColorSpace(.sRGB) {
        return SIMD3(Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent))
      }
    }
    return nil
  }
  func placement(_ draft: String?, range: NSRange?, follow first: WordBox? = nil) -> WordBox? {
    guard let fieldFrame = frame else { return nil }
    let em: CGFloat = 14
    let start = range?.location ?? insertion.caret
    var pos = CGPoint(
      x: fieldFrame.minX + (maySend ? 1 : 4), y: fieldFrame.minY + min(11, fieldFrame.height / 2))
    if let b = box(field, NSRange(location: start, length: 0)), b.height > 0,
      fieldFrame.insetBy(dx: -2, dy: -2).contains(CGPoint(x: b.midX, y: b.midY))
    {
      pos = CGPoint(x: b.minX, y: b.midY)
    } else if start > 0 || !maySend {
      pos = CGPoint(x: fieldFrame.minX + 4, y: fieldFrame.maxY - 7)
    }
    var result = WordBox(pos, edge: fieldFrame.maxX, em: em)
    result.viewport = fieldFrame
    guard let draft, let range, range.length > 0, NSMaxRange(range) <= draft.utf16.count else {
      return result
    }
    let ns = draft as NSString
    var items = [(String, CGRect)]()
    var offset = 0
    var ink = color(field, start)
    func add(_ e: AXUIElement, _ base: Int, _ span: NSRange) {
      let limit = max(span.location, NSMaxRange(span) - 380)
      let cut = ns.rangeOfComposedCharacterSequence(at: limit)
      let adjusted = NSRange(location: cut.location, length: NSMaxRange(span) - cut.location)
      ns.enumerateSubstrings(in: adjusted, options: .byComposedCharacterSequences) { ch, r, _, _ in
        guard let ch, r.location >= base, !ch.contains("\n"), first == nil || WordBox.visible(ch),
          let b = self.box(e, NSRange(location: r.location - base, length: r.length)),
          b.width > 0, b.intersects(fieldFrame.insetBy(dx: -2, dy: -2))
        else { return }
        items.append((ch, b))
      }
    }
    func visit(_ e: AXUIElement, _ depth: Int) {
      guard depth < 7, offset < ns.length else { return }
      for c in (attribute(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
        if Self.string(c, kAXRoleAttribute) == kAXStaticTextRole,
          let s = Self.string(c, kAXValueAttribute), !s.isEmpty
        {
          let found = ns.range(
            of: s, options: .literal, range: NSRange(location: offset, length: ns.length - offset))
          if found.location == NSNotFound { continue }
          offset = NSMaxRange(found)
          let shared = NSIntersectionRange(found, range)
          if shared.length > 0 {
            if ink == nil { ink = color(c, shared.location - found.location) }
            add(c, found.location, shared)
          }
        } else {
          visit(c, depth + 1)
        }
      }
    }
    if !maySend { add(field, 0, range) }
    if items.isEmpty { visit(field, 0) }
    if items.isEmpty && maySend { add(field, 0, range) }
    if let ink {
      result.ink = ink
      result.hasColor = true
    }
    if let first {
      guard let r = items.last?.1 else { return nil }
      // 汉字的宽就是字号，行高只能估
      let wide = items.last {
        $0.0.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
      }
      result.em = max(10, min(48, wide?.1.width ?? r.height * 0.875))
      result.tail = items
      return result.ending(at: r, from: first)
    }
    if !items.isEmpty {
      result.lay(items)
    } else {
      result.origin = CGPoint(x: fieldFrame.minX + 2, y: fieldFrame.maxY - 8)
      result.period = CGPoint(x: fieldFrame.minX + 4, y: fieldFrame.maxY - 2)
      result.base = fieldFrame.maxY + 4
      result.left = fieldFrame.minX + 2
    }
    return result
  }
}

// A cheap, read-only pass while dictating. Only the last few visible composed characters
// need a rectangle. Save per-glyph sampling for the stable draft.
extension WordBox {
  // 最后几个看得见的字，和本次一共新增了几个
  static func lastWords(_ value: String, in span: NSRange, limit: Int = 6) -> (
    range: NSRange, total: Int
  )? {
    guard let end = lastPrinted(value, in: span) else { return nil }
    var starts = [Int]()
    let whole = NSRange(location: span.location, length: NSMaxRange(end) - span.location)
    (value as NSString).enumerateSubstrings(in: whole, options: .byComposedCharacterSequences) {
      ch, r, _, _ in
      if let ch, Self.visible(ch) { starts.append(r.location) }
    }
    guard let from = starts.suffix(limit).first else { return nil }
    return (NSRange(location: from, length: NSMaxRange(end) - from), starts.count)
  }
  static func visible(_ ch: String) -> Bool {
    ch.rangeOfCharacter(
      from: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: "\u{200B}")).inverted)
      != nil
  }
  static func lastPrinted(_ value: String, in span: NSRange) -> NSRange? {
    let ns = value as NSString
    guard span.length > 0, span.location >= 0, NSMaxRange(span) <= ns.length else { return nil }
    let r = ns.rangeOfCharacter(
      from: CharacterSet.whitespacesAndNewlines
        .union(.init(charactersIn: "\u{200B}")).inverted, options: .backwards, range: span)
    guard r.location != NSNotFound else { return nil }
    let cluster = ns.rangeOfComposedCharacterSequence(at: r.location)
    return NSIntersectionRange(cluster, span) == cluster ? cluster : nil
  }
  func ending(at r: CGRect, from first: WordBox) -> WordBox {
    var copy = self
    copy.origin = .init(x: min(r.maxX, edge), y: r.midY)
    copy.period = copy.origin
    copy.base = r.midY + em * 0.68
    copy.measured = 1
    let sameRow = abs(first.origin.y + viewport.minY - first.viewport.minY - r.midY) < em * 0.76
    let margin = sameRow ? max(0, first.origin.x - first.viewport.minX) : 0
    copy.left = min(copy.origin.x, viewport.minX + margin)
    return copy
  }
  static func liveEditor(_ e: NSTextView, words: NSRange, first: WordBox) -> Self? {
    guard var base = editor(e, span: nil), NSMaxRange(words) <= e.string.utf16.count else {
      return nil
    }
    (e.string as NSString).enumerateSubstrings(in: words, options: .byComposedCharacterSequences) {
      ch, r, _, _ in
      let box = flip(e.firstRect(forCharacterRange: r, actualRange: nil))
      if let ch, visible(ch), box.width > 0, box.intersects(base.viewport) {
        base.tail.append((ch, box))
      }
    }
    guard let last = base.tail.last?.1 else { return nil }
    return base.ending(at: last, from: first)
  }
}
