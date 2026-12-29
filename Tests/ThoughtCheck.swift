import AppKit

// 收音段颗粒的硬规则。输入是系统合成语音的 10 毫秒峰值，不是任何人的声音。
struct Take: Codable {
  var text: String
  var bins: [Float]
  var events: [[Double]]
  var stop, total: Double
}
@main struct ThoughtCheck {
  static let em = 14.0
  static func run(
    _ take: Take, wrap: Int, gain: Float = 1, ear: Ear = Ear(),
    each: (Double, Thought, [Dot], Int) -> Void = { _, _, _, _ in }
  ) -> (ear: Ear, moved: Double, left: Int, over: Int, caught: Int) {
    let chars = take.text.map(String.init)
    let edge = wrap < 99 ? 40 + em * (Double(wrap) + 0.4) : 900
    func box(_ i: Int) -> CGRect {
      CGRect(
        x: 40 + Double(i % wrap) * em, y: 90 - em / 2 + Double(i / wrap) * em * 1.6, width: em,
        height: em)
    }
    var b = Thought()
    b.ear = ear
    b.open(caret: CGPoint(x: 40, y: 90), em: em, edge: edge)
    var fed = 0
    var seen = 0
    var poll = 0.0
    var done = false
    var landed = Double.infinity
    var result = (ear: ear, moved: 0.0, left: 0, over: 0, caught: 0)
    for f in 0..<Int(take.total * 60) {
      let t = Double(f) / 60
      while Double(fed + 7) * 0.01 <= t && !done {
        b.hear(take.bins[fed..<fed + 7].map { $0 * gain }, arrived: t)
        fed += 7
      }
      if t >= poll {
        poll += 0.1
        let n = Int(take.events.last(where: { $0[0] <= t })?[1] ?? 0)
        if n != seen {
          seen = n
          let old = b.grains.map { ($0, b.place($0, t)) }
          b.text(
            (max(0, n - 6)..<n).map { Glyph(chars[$0], box($0), em: em) }, total: n, em: em,
            edge: edge, at: t)
          for (i, q) in old.enumerated() where q.0.born <= t {
            if b.grains[i].caught < .infinity {
              result.caught += 1
              continue
            }
            let p = b.place(b.grains[i], t)
            result.moved = max(result.moved, hypot(p.x - q.1.x, p.y - q.1.y))
          }
          if done { landed = t }
        }
      }
      if t >= take.stop && !done {
        done = true
        b.stop(at: t)
        landed = t
      }
      let marks = b.frame(t)
      each(t, b, marks, seen)
      result.over += marks.filter { Double($0.rect.x) > edge }.count
      if t > landed + 0.55 {
        let words = (max(0, seen - 6)..<seen).map { box($0).insetBy(dx: 0, dy: -2) }
        let n = marks.filter { d in
          d.ink.w > 0.04
            && words.contains { $0.contains(CGPoint(x: Double(d.rect.x), y: Double(d.rect.y))) }
        }.count
        result.left = max(result.left, n)
      }
    }
    result.ear = b.ear
    return result
  }
  static func main() throws {
    _ = NSApplication.shared
    let take = try JSONDecoder().decode(
      Take.self, from: Data(contentsOf: URL(fileURLWithPath: "Tests/Fixtures/ribbon.json")))
    for wrap in [999, 9] {
      let r = run(take, wrap: wrap)
      print(
        wrap < 99 ? "换行" : "单行", "收进新字", r.caught, "其余被跳字挪动", r.moved, "停稳后压字", r.left,
        "越过右边", r.over)
      precondition(r.caught > 200 && r.moved < 0.001 && r.left == 0 && r.over == 0)
    }
    // 轻声和重音要一眼分得出。换个更远或更近的麦，说一两句之后也一样
    for gain: Float in [1, 0.25, 4] {
      var ear = Ear()
      if gain != 1 { ear = run(take, wrap: 999, gain: gain).ear }
      var light = [Dot]()
      var heavy = [Dot]()
      _ = run(take, wrap: 999, gain: gain, ear: ear) { t, _, m, _ in
        if t > 1.4 && t < 1.85 { light += m }
        if t > 2.9 && t < 3.2 { heavy += m }
      }
      func look(_ m: [Dot], _ span: Double) -> (Double, Double) {
        let w = m.map { Double($0.ink.w * $0.rect.z * $0.rect.z) }
        let sum = max(1e-9, w.reduce(0, +))
        let y = zip(m, w).reduce(0) { $0 + Double($1.0.rect.y) * $1.1 } / sum
        let v = zip(m, w).reduce(0) { $0 + pow(Double($1.0.rect.y) - y, 2) * $1.1 } / sum
        return (sum / span, 4 * v.squareRoot() / em)
      }
      let a = look(light, 0.45)
      let b = look(heavy, 0.3)
      print(
        "音量 ×\(gain)", String(format: "重比轻 亮 %.1f 倍，高 %.1f 倍", b.0 / a.0, b.1 / a.1), "平时",
        String(format: "%.1f dB", ear.usual))
      precondition(b.0 / a.0 > 4 && b.1 / a.1 > 2)
    }
    // 输入框换行往上顶：颗粒跟着纸走。只多几个字：不动
    var b = Thought()
    b.open(caret: CGPoint(x: 40, y: 90), em: em, edge: 900)
    func words(_ n: Int, _ dy: Double) -> [Glyph] {
      (0..<n).map {
        Glyph("字", CGRect(x: 40 + Double($0) * em, y: 83 + dy, width: em, height: em), em: em)
      }
    }
    b.text(words(4, 0), total: 4, em: em, edge: 900, at: 0)
    b.hear(Array(repeating: 0.002, count: 30) + Array(repeating: 0.04, count: 20), arrived: 0.5)
    let t = 0.7
    let before = b.grains.map { b.place($0, t) }
    b.text(words(5, -22), total: 5, em: em, edge: 900, at: t)
    let after = b.grains.map { b.place($0, t) }
    precondition(!before.isEmpty)
    precondition(
      zip(before, after).allSatisfy { abs($0.x - $1.x) < 0.001 && abs($0.y - 22 - $1.y) < 0.001 })
    // 拿不到电平：粒数稳定，不演出轻重
    var c = Thought()
    c.open(caret: CGPoint(x: 40, y: 90), em: em, edge: 900)
    var counts = [Int]()
    for i in 0..<240 {
      c.drift(until: Double(i) / 60)
      let n = c.frame(Double(i) / 60).count
      if i > 150 { counts.append(n) }
    }
    print("没有电平时粒数", counts.min()!, "到", counts.max()!)
    precondition(counts.min()! > 100 && Double(counts.max()!) / Double(counts.min()!) < 1.25)
    // 中途退出：0.7 秒内散完
    c.scatter(at: 4)
    precondition(c.frame(4.1).count > 50 && c.frame(4.7).isEmpty)
    print("颗粒规则 OK")
  }
}
