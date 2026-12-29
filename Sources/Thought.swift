import AppKit
import simd

// 收音段：念头。独立文件，只依赖 Brush.swift 里的 Dot。单位：em = 一个字宽，时间 = 秒。
//
// 一粒颗粒出生时记下三件事：在哪一笔上出生、那 10 毫秒的声音多大、几点出生。
// 之后它的路只由这三件事决定，光标再跳也改不了它。它往前飞，大约一秒后正好到
// 自己那个字要落的位置；字落下来，它就收进笔画。没等到字的，在原处散完。

/// 把 10ms 峰值换成「比你平时响多少」。只在内存里留几个数，不存声音。
/// 用相对响度分辨轻重。初值只影响起步，随后按当前输入自适应。
struct Ear {
  private(set) var floor: Double?  // 屋里的底噪，dB
  private(set) var usual = -29.5  // 起始估计值，dB，非硬件标定值
  private var fast = -90.0
  private var crest = -90.0  // 最近的音节有多响
  /// loud：0 没说话，0.45 轻，0.7 平时，1 响。hit：比平时高出 2.5 dB 才开始有，这就是重音。
  mutating func take(_ peak: Float) -> (loud: Double, hit: Double) {
    let db = 20 * log10(max(1e-5, Double(peak)))
    fast += (db - fast) * (db > fast ? 0.62 : 0.20)  // 起得快，落约 50ms，停顿才断得干净
    if db < -78 { return (0, 0) }  // 设备刚打开时是一串零，不能当底噪
    var low = floor ?? min(db, -40)
    // 往下跟得快。没人说话时往上每秒 2 dB，说话时每秒 0.4 dB
    low += db < low ? (db - low) * 0.08 : fast < usual - 12 ? 0.02 : 0.004
    low = min(low, usual - 16)
    floor = low
    if fast < low + 8 { return (0, 0) }
    crest = max(fast, crest - 0.1)
    // 平时每秒最多挪 0.6 dB，轻重不会被抹平。换了麦、离得远近差很多时，一两秒内追上
    let off = crest - usual
    usual += abs(off) > 7 ? (off > 0 ? 0.08 : -0.08) : fast > usual ? 0.006 : -0.006
    func cl(_ v: Double) -> Double { min(1, max(0, v)) }
    return (max(0.10, cl((fast - usual + 11) / 16)), cl((fast - usual - 2.5) / 4.5))
  }
}

struct Glyph {
  let ch: String
  let rect: CGRect  // 辅助功能给的字框
  let strokes: [CGPoint]  // 笔画上的点，和 rect 同一坐标
  private static var cache = [String: [CGPoint]]()
  init(_ ch: String, _ rect: CGRect, em: Double) {
    self.ch = ch
    self.rect = rect
    let key = "\(ch)\(Int(em * 4))"
    if Self.cache[key] == nil {
      let n = Int(ceil(em * 3))
      let font = NSFont(name: "PingFangSC-Regular", size: em) ?? .systemFont(ofSize: em)
      let line = CTLineCreateWithAttributedString(
        NSAttributedString(string: ch, attributes: [.font: font, .foregroundColor: NSColor.white]))
      var px = [UInt8](repeating: 0, count: n * n)
      var out = [CGPoint]()
      px.withUnsafeMutableBytes { raw in
        guard
          let c = CGContext(
            data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        else { return }
        c.scaleBy(x: 2, y: 2)
        c.textPosition = CGPoint(x: em * 0.25, y: em * 0.39)
        CTLineDraw(line, c)
        for i in 0..<(n * n) where raw[i] > 90 {
          out.append(CGPoint(x: Double(i % n) / 2 - em * 0.25, y: Double(i / n) / 2 - em * 0.75))
        }
      }
      Self.cache[key] = out
    }
    strokes = (Self.cache[key] ?? []).map { CGPoint(x: $0.x + rect.minX, y: $0.y + rect.midY) }
  }
}

struct Thought {
  struct Grain {
    var born, life, em: Double
    var home: CGPoint, row: Double  // 哪一笔、哪一行
    var loud, hit, lane, speed, size, u, v: Double
    var pop: SIMD2<Double>
    var until = Double.infinity  // 提前收场的时刻
    var caught = Double.infinity, from = CGPoint.zero, into = CGPoint.zero
    var rest = false
  }
  var ear = Ear()
  var ink = SIMD3<Float>(repeating: 0.94)
  var near = SIMD3<Float>(1, 0.859, 0.584), far = SIMD3<Float>(0.867, 0.569, 0.749)
  var amount = 1.0
  private(set) var grains = [Grain]()
  private var em = 14.0, edge = 0.0, caret = CGPoint.zero
  private var tail = [Glyph](), count = 0, debt = 0.0, stopped = Double.infinity, drifted = 0.0
  private var seed: UInt64 = 20_261_230
  private static let lag = 0.6  // 真机录屏：字比声音晚 0.65 到 1.1 秒
  private static let delay = 0.08  // 吃掉「一包一包」到达的抖动

  private mutating func rnd() -> Double {
    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return Double(seed >> 33) / Double(1 << 31)
  }
  private mutating func bell() -> Double { sqrt(-2 * log(max(1e-6, rnd()))) * cos(6.2832 * rnd()) }
  private func cl(_ v: Double) -> Double { min(1, max(0, v)) }
  private func soft(_ v: Double) -> Double {
    let a = cl(v)
    return a * a * (3 - 2 * a)
  }
  private func mix(_ a: CGPoint, _ b: CGPoint, _ k: Double) -> CGPoint {
    .init(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)
  }

  mutating func open(caret: CGPoint, em: Double, edge: Double) {
    grains.removeAll(keepingCapacity: true)
    tail = []
    count = 0
    debt = 0
    stopped = .infinity
    drifted = 0
    self.caret = caret
    self.em = em
    self.edge = edge
  }

  // MARK: 出生。每 10 毫秒按这一格的声音决定生几粒
  mutating func hear(_ bins: [Float], arrived: Double) {
    for (i, peak) in bins.enumerated() {
      let at = arrived - Double(bins.count - 1 - i) * 0.01
      if at > stopped { return }
      let (loud, hit) = ear.take(peak)
      // 停顿时只剩零星几粒：在听，但没有话
      debt += (loud < 0.03 ? 14 : 130 + 900 * pow(loud, 1.9) + 1500 * hit) * 0.01 * amount
      while debt >= 1 {
        debt -= 1
        birth(at + Self.delay + rnd() * 0.01, loud, hit)
      }
    }
  }
  // 关了「随声音」、或者拿不到电平：一直同样多，不假装听见了轻重
  mutating func drift(until t: Double) {
    let from = max(drifted, t - 0.1)
    drifted = t
    if t > stopped || t <= from { return }
    debt += (t - from) * 250 * amount
    while debt >= 1 {
      debt -= 1
      birth(t, 0.35, 0)
    }
  }
  private mutating func birth(_ t: Double, _ loud: Double, _ hit: Double) {
    // 从末尾三个字的笔画里出来，越靠后越多。没有字的时候从光标出来
    var home = CGPoint(
      x: caret.x + em * 0.12 + abs(bell()) * em * 0.10, y: caret.y + bell() * em * 0.20)
    if !tail.isEmpty {
      let r = rnd()
      let k = max(0, tail.count - 1 - (r < 0.60 ? 0 : r < 0.90 ? 1 : 2))
      let s = tail[k].strokes
      home =
        s.isEmpty
        ? CGPoint(x: tail[k].rect.midX, y: tail[k].rect.midY)
        : s[Int(rnd() * Double(s.count)) % s.count]
    }
    // 四成走在三股慢慢交错的细流里，其余是散的。成股才像气，全散就只是灰
    var lane = bell()
    if rnd() < 0.42 {
      lane = 1.2 * sin(t * 2.3 + 2.094 * floor(rnd() * 3)) + bell() * 0.17
    } else {
      lane *= exp(0.38 * bell())
    }  // 长尾巴，外围没有边
    let u = rnd()
    let v = rnd()
    grains.append(
      Grain(
        born: t, life: 1.30 + 0.62 * rnd(), em: em, home: home,
        row: tail.last.map { Double($0.rect.midY) } ?? caret.y, loud: loud, hit: hit, lane: lane,
        speed: (3.9 + 1.2 * loud + 1.1 * hit) * exp(0.13 * bell()),
        size: (0.70 + 0.62 * v * v) * (1 + (rnd() < 0.12 ? 0.35 * hit : 0.08 * loud)), u: u, v: v,
        pop: .init(0.30 + 0.85 * bell(), bell())))
  }

  // MARK: 路。只看出生时记下的东西
  func place(_ g: Grain, _ t: Double) -> CGPoint {
    let s = max(0, t - g.born)
    let em = g.em
    if g.rest {
      let k = 1 - exp(-s / 0.34)
      let c = CGPoint(
        x: g.into.x + em * (0.42 * g.pop.x + 0.07 * sin(t * 0.9 + g.u * 6.3)),
        y: g.into.y + em * (0.17 * g.pop.y + 0.05 * cos(t * 1.1 + g.v * 6.3)))
      return mix(g.home, c, k)
    }
    let power = pow(g.loud, 2.2)
    let openUp = 1 - exp(-s / 0.36)
    let run = g.speed * 1.5 * (1 - exp(-s / 1.5)) * soft(s / 0.20)  // 先在笔画里停一下，再走
    let sway = (0.05 + 0.26 * power + 0.26 * g.hit) * openUp  // 同一股一起摆
    let burst = (0.04 + 0.14 * power + 0.20 * g.hit) * (1 - exp(-s / 0.12))  // 蹦出来的那一下
    let wide = (0.045 + 0.40 * power + 0.20 * g.hit) * openUp * (1 + 0.28 * s)
    let x = run + burst * g.pop.x + sway * 0.7 * cos(1.9 * t + 1.3 * g.lane)
    let y =
      g.lane * wide + burst * g.pop.y * 0.8 - 0.20 * power * openUp
      + sway
      * (sin(1.25 * run - 2.4 * t + 0.8 * g.lane) + 0.45 * sin(2.6 * run + 1.6 * t - 1.5 * g.lane))
    // 慢慢离开出生那一笔的高度，回到这一行的中线附近
    return CGPoint(x: g.home.x + em * x, y: g.home.y + (g.row - g.home.y) * openUp * 0.8 + em * y)
  }

  // MARK: 字变了。glyphs = 本次新增文字的最后几个字（建议 6 个），total = 本次新增总字数
  mutating func text(
    _ glyphs: [Glyph], total: Int, em size: Double, edge right: Double, at t: Double
  ) {
    em = size
    edge = right
    follow(glyphs, total)
    let fresh = max(0, min(glyphs.count, total - count))
    let added = glyphs.suffix(fresh)
    tail = glyphs
    count = total
    guard let end = glyphs.last?.rect else { return }
    for i in grains.indices
    where grains[i].caught == .infinity && grains[i].born <= t && !grains[i].rest {
      let p = place(grains[i], t)
      let ripe = t - grains[i].born > Self.lag || t > stopped
      // 一，在新字落下的位置：收进这个字的笔画，靠左的字先收。
      // 收不收看离字多远，越远机会越小。用方框一刀切会切出一条看得见的直边
      var pick: Int?
      if ripe,
        let k = added.indices.min(by: {
          abs(added[$0].rect.midX - p.x) < abs(added[$1].rect.midX - p.x)
        }), !added[k].strokes.isEmpty
      {
        let r = added[k].rect
        let dx = max(0, r.minX - p.x, p.x - r.maxX) / em
        let dy = max(0, abs(p.y - r.midY) / em - 0.6)
        if rnd() < 0.95 * exp(-pow(dx / 0.62, 2) - pow(dy / 0.75, 2)) { pick = k }
      }
      if let k = pick {
        let s = added[k].strokes
        var best = s[Int(rnd() * Double(s.count)) % s.count]
        for _ in 0..<5 {
          let q = s[Int(rnd() * Double(s.count)) % s.count]
          if hypot(q.x - p.x, q.y - p.y) < hypot(best.x - p.x, best.y - p.y) { best = q }
        }
        grains[i].caught = t + 0.035 * Double(k - added.startIndex) + 0.05 * rnd()
        grains[i].from = place(grains[i], grains[i].caught)
        grains[i].into = best
      } else if ripe && abs(p.y - end.midY) < em * 1.6 && p.x < end.maxX - em * 0.1 {
        grains[i].until = min(grains[i].until, t + 0.22)  // 二，该落的已经落了，还压着字：让开，好读
      }  // 三，刚出生的、还在前面飞的：什么都不做
    }
  }

  // 输入框换行会把整段往上顶，滚动也会。旧字全都挪了同样的距离，才算纸在动，颗粒跟着纸走。
  // 只是多了几个字，不算
  private mutating func follow(_ glyphs: [Glyph], _ total: Int) {
    var delta: CGPoint?
    var same = 0
    for (i, g) in glyphs.enumerated() {
      let k = total - glyphs.count + i - (count - tail.count)
      guard tail.indices.contains(k), tail[k].ch == g.ch else { continue }
      let d = CGPoint(x: g.rect.minX - tail[k].rect.minX, y: g.rect.midY - tail[k].rect.midY)
      if let e = delta, hypot(e.x - d.x, e.y - d.y) > 1 { return }
      delta = d
      same += 1
    }
    guard let d = delta, same > 1 || count == 1, hypot(d.x, d.y) > 1 else { return }
    for i in grains.indices {
      grains[i].home.x += d.x
      grains[i].home.y += d.y
      grains[i].row += d.y
      grains[i].from.x += d.x
      grains[i].from.y += d.y
      grains[i].into.x += d.x
      grains[i].into.y += d.y
    }
  }

  // MARK: 停。不再出生；压着字的先收走，前面的留给还没到的最后几个字
  mutating func stop(at t: Double) {
    stopped = t
    let right = tail.last.map { Double($0.rect.maxX) } ?? caret.x
    for i in grains.indices where grains[i].caught == .infinity {
      if grains[i].born > t {
        grains[i].until = 0
      } else if place(grains[i], t).x < right + em * 0.15 {
        grains[i].until = min(grains[i].until, t + 0.20)
      }
    }
  }
  // 文字稳定后，几粒从末字走出来，站在旁边等。位置变了就换一批，不拖旧的
  mutating func wait(beside c: CGPoint, at t: Double) {
    for i in grains.indices
    where grains[i].rest && hypot(grains[i].into.x - c.x, grains[i].into.y - c.y) > em * 0.3 {
      grains[i].until = min(grains[i].until, t + 0.25)
    }
    guard let s = tail.last?.strokes, !s.isEmpty,
      !grains.contains(where: { $0.rest && $0.until == .infinity })
    else { return }
    for _ in 0..<Int(20 * amount) {
      var g = Grain(
        born: t + rnd() * 0.3, life: 1e9, em: em, home: s[Int(rnd() * Double(s.count)) % s.count],
        row: c.y, loud: 0.4, hit: 0, lane: 0, speed: 0,
        size: 0.8 + 0.7 * rnd(), u: rnd(), v: rnd(), pop: .init(bell(), bell()))
      g.into = c
      g.rest = true
      grains.append(g)
    }
  }

  // 确认段的颗粒团接手，这几粒退场
  mutating func leave(at t: Double) {
    for i in grains.indices where grains[i].rest {
      grains[i].until = min(grains[i].until, t + 0.35)
    }
  }
  // 中途退出：不再出生，在飞的各自散掉，不一起消失
  mutating func scatter(at t: Double) {
    stopped = min(stopped, t)
    for i in grains.indices {
      grains[i].until = grains[i].born > t ? 0 : min(grains[i].until, t + 0.25 + 0.4 * grains[i].v)
    }
  }
  // 面板至少要盖住的范围
  func extent(_ t: Double) -> CGRect {
    grains.reduce(CGRect.null) { box, g in
      let p = t > g.caught ? g.into : place(g, t)
      return box.union(CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4))
    }
  }

  // MARK: 画
  mutating func frame(_ t: Double) -> [Dot] {
    grains.removeAll { t > $0.born + $0.life || t > $0.until || t > $0.caught + 0.42 }
    var out = [Dot]()
    out.reserveCapacity(grains.count)
    for g in grains where t >= g.born {
      let s = t - g.born
      let a = s / g.life
      var p = place(g, t)
      var alpha = (0.42 + 0.42 * pow(g.loud, 1.3) + 0.16 * g.hit) * (0.62 + 0.38 * g.v)
      // 出生时是字的颜色，离开笔画才显出自己的颜色
      var tone = near + (far - near) * Float(soft((a - 0.15) / 0.75))
      var own = soft(s / 0.24)
      alpha *=
        soft(s / 0.13) * (g.rest ? 0.72 : 1 - soft((a - 0.46) / 0.54))
        * exp(-0.16 * g.lane * g.lane)
      if t > g.caught {  // 收进笔画：走到位，变回字的颜色，不见
        let k = t - g.caught
        let q = 1 - pow(1 - cl(k / 0.19), 3)
        p = mix(g.from, g.into, q)
        alpha = max(alpha, 0.55) * (1 - soft((k - 0.15) / 0.27))
        own *= 1 - soft((k - 0.10) / 0.20)
      }
      if g.until < .infinity { alpha *= cl((g.until - t) / 0.20) }
      alpha *= soft((edge - p.x) / (em * 1.3))  // 靠近右边界自己淡掉，不撞墙
      if alpha < 0.012 { continue }
      tone = ink + (tone - ink) * Float(own)
      let r = max(0.36, g.em / 20 * (0.34 + 0.27 * g.u) * g.size)
      out.append(
        Dot(
          rect: .init(Float(p.x), Float(p.y), Float(r), Float(r)),
          ink: .init(tone, Float(min(1, alpha))), style: .zero))
    }
    return out
  }
}
