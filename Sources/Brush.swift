import AppKit
import simd

struct Dot {
  var rect, ink, style: SIMD4<Float>
}
enum Palette: String, CaseIterable {
  case ink = "随正文"
  case tide = "潮汐"
  case iris = "鸢尾"
  case amber = "琥珀"
  // speaking head and wake, settling, review, first press
  func colors(_ text: SIMD3<Float>) -> [SIMD3<Float>] {
    let dark = dot(text, SIMD3<Float>(0.21, 0.72, 0.07)) > 0.5
    let hex: [Int]
    switch self {
    case .ink: return Array(repeating: text, count: 5)
    case .tide:
      hex =
        dark
        ? [0x61F5D3, 0x668BFF, 0xA4B9FF, 0x72DDF9, 0xFFCF84]
        : [0x007E78, 0x3C51D4, 0x6552B7, 0x00699C, 0xA36907]
    case .iris:
      hex =
        dark
        ? [0x96C9FF, 0xDF82FF, 0xE7ADF7, 0xCAB5FF, 0xFFCB92]
        : [0x165BB2, 0x9E3AC1, 0xAB4683, 0x6243C0, 0xA56102]
    case .amber:
      hex =
        dark
        ? [0xFFDB95, 0xDD91BF, 0xF4B8CD, 0xFFE1AB, 0x7CE6E8]
        : [0x925600, 0x973C73, 0xA24C6F, 0x845607, 0x007578]
    }
    return hex.map { SIMD3<Float>(Float($0 >> 16), Float($0 >> 8 & 255), Float($0 & 255)) / 255 }
  }
}
enum Density: String, CaseIterable {
  case light = "疏"
  case regular = "适中"
  case rich = "浓"

  var factor: Double {
    switch self {
    case .light: return 0.48
    case .regular: return 1
    case .rich: return 2.1
    }
  }
  // 收音阶段按密度调节粒子的产生速率，浓档为基准。
  var flow: Double {
    switch self {
    case .light: return 0.38
    case .regular: return 0.68
    case .rich: return 1
    }
  }
  func count(_ base: Int) -> Int { Int((Double(base) * factor).rounded()) }
}

struct Brush {
  enum Phase {
    case off, starting, speaking, gathering, landing, ready, half, sending, retract, fade, sent,
      undo
  }
  struct Particle {
    let a, r, p, q, u, v, w, s, y: Double
    init(_ n: () -> Double) {
      a = n() * 6.283
      r = pow(n(), 0.62)
      p = n() * 6.283
      q = n() * 6.283
      u = n()
      v = n()
      w = n()
      s = 0.8 + n() * 0.75
      y = sin(a) * r
    }
  }
  static let red = SIMD3<Float>(0.91, 0.23, 0.155)
  static let grains: [Particle] = {
    var seed = 4127
    func rand() -> Double {
      seed = (seed * 16807) % 2_147_483_647
      return Double(seed) / 2_147_483_647
    }
    return (0..<1100).map { _ in Particle(rand) }
  }()
  static let gather = 0.26, half = 0.26, full = 0.2, lay = 0.18, snap = 0.14
  var phase = Phase.off
  var palette = Palette.ink
  var density = Density.regular
  var followed = false
  // 收音段的颗粒。规则见 Thought.swift
  var thought = Thought()
  // 有真实电平在来。没有时颗粒只慢慢飘，不假装听见轻重
  var live = false
  private var heard = -100.0
  mutating func begin(_ box: WordBox) {
    thought.open(caret: box.origin, em: box.em, edge: box.edge)
    track(box)
  }
  mutating func track(_ box: WordBox) {
    origin = box
    followed = box.measured > 0
  }
  // 末尾几个字和本次新增总字数。在飞的颗粒不会被这一步挪动
  mutating func words(_ box: WordBox, total: Int, at time: Double) {
    track(box)
    if calm { return }
    thought.text(
      box.tail.map { Glyph($0.0, $0.1, em: box.em) }, total: total, em: box.em, edge: box.edge,
      at: time)
  }
  // bins 是 10 毫秒一格的峰值，arrived 是最后一格到达的时刻
  mutating func hear(_ bins: [Float], arrived: Double) {
    if bins.isEmpty || calm { return }
    heard = arrived
    tint()
    thought.hear(bins, arrived: arrived)
  }
  private mutating func tint() {
    let shades = palette.colors(g.ink)
    thought.ink = g.ink
    thought.near = shades[0]
    thought.far = shades[1]
    thought.amount = density.flow
  }
  var since = 0.0, open = 0.0, stop = 0.0, landed = 0.0, ready = 0.0, snapAt = -100.0
  var snapFraction = 0.0, held: Double?
  var hearEnd: Double?
  var commands = false, sendable = false, calm = false
  var volume = 0.0, hold = 2.2
  var origin = WordBox(.zero, edge: 0), g = WordBox(.zero, edge: 0)
  var marks = [Dot]()
  mutating func set(_ p: Phase, _ t: Double) {
    if p == .gathering && phase == .speaking { thought.stop(at: t) }
    if p == .ready || p == .half || p == .gathering && phase == .landing { thought.leave(at: t) }
    if p == .fade { thought.scatter(at: t) }
    phase = p
    since = t
  }
  mutating func frame(_ t: Double) {
    marks.removeAll(keepingCapacity: true)
    if phase == .off { return }
    let e = g.em
    let unit = e / 20
    let dt = max(t - since, 0)
    let shades = palette.colors(g.ink)
    var ink = shades[3]
    if phase == .speaking || phase == .starting { ink = shades[0] }
    if phase == .gathering || phase == .landing { ink = shades[2] }
    if phase == .half || phase == .sending { ink = shades[4] }
    if phase == .half && !calm {
      ink = shades[3] + (ink - shades[3]) * Float(min(1, dt / Self.half))
    }
    if phase == .retract && !calm {
      ink += (shades[4] - ink) * Float(max(0, 1 - dt / 0.24))
    }
    let still = calm
    func cl(_ v: Double) -> Double { min(1, max(v, 0)) }
    func out(_ u: Double) -> Double { 1 - pow(1 - cl(u), 3) }
    func smooth(_ u: Double) -> Double {
      let a = cl(u)
      return a * a * (3 - 2 * a)
    }
    func mix(_ a: Double, _ b: Double, _ v: Double) -> Double { a + (b - a) * v }
    func point(_ x: Double, _ y: Double, _ a: Double, _ r: Double, _ c: SIMD3<Float>) {
      guard a >= 0.012, r > 0 else { return }
      marks.append(
        Dot(
          rect: .init(Float(x), Float(y), Float(r), Float(r)), ink: .init(c, Float(cl(a))),
          style: .zero))
    }
    let cx = origin.origin.x
    let cy = origin.origin.y
    if phase == .starting || (phase == .speaking && t < open + 0.5) {
      let opacity = phase == .starting ? 1 : 1 - cl((t - open) / 0.5)
      for p in Self.grains.prefix(16) {
        point(
          cx + e * (0.33 + p.u * 0.47), cy + e * 0.38 * p.y, opacity * (0.38 + p.w * 0.6),
          max(0.38, p.s * unit * 0.43), ink)
      }
    }
    if still {
      // 减弱动态：只有几粒静止的灰停在末字旁边，不飞也不闪
      if phase == .speaking || phase == .gathering {
        let rest = origin.measured > 0 ? origin.cloudOrigin : origin.outside(origin.origin)
        for p in Self.grains.prefix(density.count(44)) {
          point(
            rest.x + e * 0.62 * cos(p.a) * p.r, rest.y + e * 0.34 * p.y, 0.3 + 0.4 * p.v,
            max(0.38, unit * (0.35 + 0.24 * p.w) * p.s), shades[0])
        }
      }
    } else {
      tint()
      if phase == .speaking && (!live || t - max(open, heard) > 1.0) { thought.drift(until: t) }
      if phase == .landing && sendable { thought.wait(beside: g.cloudOrigin, at: t) }
      // 倒数、发出、撤销各有自己的画面，收音的颗粒不混进去
      if phase != .sending && phase != .sent && phase != .undo { marks += thought.frame(t) }
    }
    if phase == .starting || phase == .speaking || phase == .gathering { return }
    if !still && phase == .undo && dt < 0.46 && !g.points.isEmpty {
      for p in Self.grains.prefix(density.count(430)) {
        let pos = g.points[Int(p.u * Double(g.points.count)) % g.points.count]
        let k = smooth((dt - (1 - p.u) * 0.13) / 0.32)
        point(
          mix(pos.x, g.period.x, k), mix(pos.y, g.period.y, k) - sin(k * 3.14) * e * 0.35 * p.w,
          0.86 * (1 - k), unit * p.s * 0.56, ink)
      }
    }
    if phase == .sent { return }
    // A discrete volume of dust. No disk, outline, underline or opaque centre.
    let center = g.cloudOrigin
    let age = max(0, (held ?? t) - since)
    let run = phase == .sending
    let clock = still ? 0.0 : (run ? (held ?? t) : t)
    let remain = 1.0 - cl(age / hold)
    let pop =
      phase == .half
      ? (still ? 1 : out(dt / Self.half))
      : phase == .retract && abs(snapAt - since) > 0.02 ? (still ? 0 : 1 - out(dt / 0.32)) : 0
    let air = hearEnd.map { cl(($0 - t) / Review.listenLimit) } ?? 1
    let idleScale = 0.42 + pop * 0.48
    let opacity = phase == .fade ? 1 - cl(dt / 0.72) : 1.0
    let listen = commands ? (0.24 + air * 0.76) : 0
    func tuft(
      _ x: Double, _ y: Double, _ scale: Double, _ weight: Double, _ amount: Double,
      _ start: SIMD3<Float>, _ end: SIMD3<Float>, _ step: Double, _ spread: Double = 0
    ) {
      guard weight > 0.01 && scale > 0.001 else { return }
      let load = amount * density.factor
      let n = max(0, Int(ceil(load)))
      for (i, p) in Self.grains.prefix(n).enumerated() {
        let wave = p.a + step * 0.43 + 0.4 * sin(p.p + step * 0.6)
        let dx = cos(wave) * p.r
        let dy = sin(wave) * p.r
        // Asymmetric eddies, seen from slightly above.
        let lobe =
          0.75 + 0.28 * sin(3 * wave + step * 0.7) + 0.19 * cos(2 * wave - step * 0.68 + p.w)
        let side = dx * lobe + 0.29 * sin(dy * 3 + p.q + step * 0.38) + 0.09 * (p.w - 0.5)
        let lift = dy * lobe * 0.69 - 0.17 * dx + 0.19 * sin(3 * dx + step + p.p * 0.36)
        let mass =
          (0.36 + 0.47 * p.v + 0.17 * (1 - p.r))
          * (density == .rich ? 1 - 0.83 * smooth((p.r - 0.45) / 0.55) : 1)
        let radius = max(0.38, unit * (0.32 + 0.27 * p.w) * p.s)
        let u = Float(cl(0.38 + 0.36 * side + 0.21 * p.w))
        let color = start + (end - start) * u
        let px = x + e * (side * scale + cos(p.q) * spread * p.w)
        let py = y + e * (lift * scale + sin(p.q) * spread * p.w)
        point(px, py, weight * mass * cl(load - Double(i)), radius, color)
      }
    }
    if run && sendable {
      let rest = still ? ceil(remain * 10) / 10 : remain
      let scale = 1.14 * pow(rest, 0.72)
      let fade = Float(smooth(1 - rest))
      let warm = SIMD3<Float>(1, 0.52, 0.18)
      let coral = SIMD3<Float>(1, 0.18, 0.31)
      let pale = g.ink * 0.86
      let left = coral + (pale - coral) * fade
      let right = warm + (pale - warm) * fade
      tuft(center.x, center.y, scale, pow(rest, 0.58), 18 + 204 * rest, left, right, clock)
      return
    }
    let bounce = t - snapAt
    if sendable && bounce >= 0 && bounce < 0.61 && !still {
      let spring = out(bounce / Self.snap)
      let drift = smooth((bounce - Self.snap) / 0.47)
      tuft(
        center.x, center.y, mix(snapFraction, 1.1, spring), 1 - drift, 148,
        Self.red + (ink - Self.red) * Float(spring), ink, clock, drift * 1.8)
    }
    if phase == .undo { return }
    if phase == .landing {
      if !still && sendable {
        let progress = smooth((t - landed) / max(0.1, ready - landed))
        tuft(
          center.x, center.y, 0.66 - 0.26 * progress, progress * 0.61, 32, shades[2], shades[3],
          clock)
      }
      return
    }
    if sendable {
      let popTint = ink + (shades[1] - ink) * Float((1 - pop) * 0.48)
      tuft(
        center.x, center.y, idleScale, opacity * (0.85 + pop * 0.15), 42 + 95 * pop, ink, popTint,
        clock)
    }
    if commands {
      let scatter = still ? 0 : min(0.58, volume * 6)
      let drift = sendable ? idleScale * 1.25 + 0.24 : 0
      tuft(
        center.x + drift * e, center.y, 0.35 + scatter,
        opacity * (0.42 + 0.58 * listen), 4 + 24 * air, shades[0], shades[1], clock * 1.6)
    }
  }
}
