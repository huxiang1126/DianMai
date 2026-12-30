import AppKit
import SwiftUI

// Preview only. No microphone, HID, editor, target or reference to a real session.
struct SampleTimer: Equatable {
  let start: TimeInterval
  let duration: TimeInterval
  var end: TimeInterval { start + duration }
  func running(at time: TimeInterval) -> Bool { time >= start && time < end }
}

struct SampleStyle: Equatable {
  var palette: Palette
  var density: Density
  var dynamic: Bool
  var dark: Bool
  var still: Bool
  var timer: SampleTimer?
}

struct MenuSample {
  static let text = "让声音像丝带"
  static let em = 26.0
  static let step = em + 0.5
  static let width = 270.0
  static let height = 84.0
  private var brush = Brush()
  private var previous: SampleStyle?
  private var fed = 0.0

  private mutating func begin(_ style: SampleStyle, at time: Double) {
    let y = Self.height / 2
    let right = Double(Self.text.count) * Self.step
    var box = WordBox(
      .init(x: right, y: y), edge: Self.width, em: Self.em,
      ink: .init(repeating: style.dark ? 0.96 : 0.10))
    box.tail = Self.text.enumerated().map { i, ch in
      (
        String(ch),
        CGRect(
          x: Double(i) * Self.step, y: y - Self.em / 2,
          width: Self.em, height: Self.em)
      )
    }
    box.measured = box.tail.count
    box.period.x += right + 22 - box.cloudOrigin.x
    brush = Brush()
    brush.g = box
    brush.palette = style.palette
    brush.density = style.density
    brush.live = style.dynamic
    brush.calm = style.still
    brush.sendable = true
    brush.begin(box)
    fed = time - 1.7
    brush.open = fed
    brush.set(.speaking, fed)
    brush.words(box, total: box.tail.count, at: fed)
  }

  // A synthetic, repeating envelope for the sample sentence, at the same 10 ms
  // resolution as the meter. Turning off dynamics uses the app's own slow drift.
  private static func level(_ time: Double) -> Float {
    let t = time.truncatingRemainder(dividingBy: 12)
    let wave = 2 * Double.pi * t / 12
    let db = -31 + 2.9 * sin(17 * wave) + 1.8 * sin(4 * wave) + 1.35 * sin(29 * wave)
    return Float(pow(10, db / 20))
  }

  mutating func marks(at time: Double, style: SampleStyle) -> [Dot] {
    let change = previous != style
    previous = style
    if let timer = style.timer, time >= timer.start && time < timer.end + 0.2 {
      if change || brush.phase != .sending {
        begin(style, at: time)
        brush.hold = timer.duration
        brush.set(.sending, timer.start)
      }
    } else {
      if change || brush.phase != .speaking || time - fed > 0.3 || time < fed {
        begin(style, at: time)
      }
      if !style.still {
        if style.dynamic {
          let count = max(0, Int((time - fed) * 100))
          let bins = (0..<count).map { Self.level(fed + Double($0 + 1) * 0.01) }
          fed += Double(count) * 0.01
          brush.hear(bins, arrived: fed)
        } else {
          while time - fed > 0.05 {
            fed += 0.05
            brush.frame(fed)
          }
          fed = time
        }
      }
    }
    brush.frame(time)
    return brush.marks
  }
}

final class SampleView: NSView {
  private var sample = MenuSample()
  private var link: CADisplayLink?
  private var style: SampleStyle?
  override var isFlipped: Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  private var now: Double { ProcessInfo.processInfo.systemUptime }

  func configure(_ value: SampleStyle) {
    guard value != style else { return }
    style = value
    needsDisplay = true
    updateLink()
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    updateLink()
  }
  func stop() {
    link?.invalidate()
    link = nil
  }
  private func updateLink() {
    guard window != nil, let style, !style.still || (style.timer?.end ?? 0) + 0.2 > now else {
      stop()
      return
    }
    guard link == nil else { return }
    let display = displayLink(target: self, selector: #selector(tick))
    display.preferredFrameRateRange = .init(minimum: 15, maximum: 30, preferred: 30)
    display.add(to: .main, forMode: .common)
    link = display
  }
  @objc private func tick() {
    needsDisplay = true
    if style?.still == true { updateLink() }
  }
  override func draw(_ dirtyRect: NSRect) {
    guard let style, let ctx = NSGraphicsContext.current?.cgContext else { return }
    let dots = sample.marks(at: now, style: style)
    ctx.clear(bounds)
    for m in dots {
      let r = CGFloat(m.rect.z)
      let x = CGFloat(m.rect.x)
      let y = CGFloat(m.rect.y)
      let opacity = min(1, min(y, bounds.height - y) / 10)
      if opacity <= 0 { continue }
      ctx.setFillColor(
        red: CGFloat(m.ink.x), green: CGFloat(m.ink.y), blue: CGFloat(m.ink.z),
        alpha: CGFloat(m.ink.w) * opacity)
      ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }
  }
}

struct SampleDust: NSViewRepresentable {
  let style: SampleStyle

  func makeNSView(context: Context) -> SampleView {
    let view = SampleView(frame: .zero)
    view.setAccessibilityElement(false)
    return view
  }
  func updateNSView(_ view: SampleView, context: Context) { view.configure(style) }
  static func dismantleNSView(_ view: SampleView, coordinator: ()) { view.stop() }
}
