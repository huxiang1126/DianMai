import AppKit
import SwiftUI

struct LineEditor: NSViewRepresentable {
  let desk: Desk
  func makeNSView(context: Context) -> NSScrollView {
    let sc = NSTextView.scrollableTextView()
    sc.drawsBackground = false
    sc.borderType = .noBorder
    sc.hasVerticalScroller = false
    sc.hasHorizontalScroller = false
    let text = sc.documentView as! NSTextView
    text.drawsBackground = false
    text.isRichText = false
    text.allowsUndo = true
    text.font = .systemFont(ofSize: 28, weight: .regular)
    text.textColor = .labelColor
    text.insertionPointColor = .labelColor
    text.textContainerInset = NSSize(width: 1, height: 6)
    text.textContainer?.lineFragmentPadding = 0
    text.isAutomaticQuoteSubstitutionEnabled = false
    text.setAccessibilityLabel("点麦试写，不对外发送")
    desk.editor = text
    DispatchQueue.main.async { [weak text] in
      if let text, let win = text.window, win.isKeyWindow { win.makeFirstResponder(text) }
    }
    return sc
  }
  func updateNSView(_ view: NSScrollView, context: Context) {}
}
struct WordButton: View {
  let title: String
  let action: () -> Void
  @State private var hovered = false
  var body: some View {
    Button(action: action) { Text(title).underline(hovered).foregroundStyle(.primary) }
      .buttonStyle(.plain).focusEffectDisabled().onHover { hovered = $0 }
  }
}
struct Score: View {
  let i: Int
  let name: String
  var density: Density = .regular
  var palette: Palette = .tide
  @Environment(\.colorScheme) private var scheme
  var body: some View {
    VStack(spacing: 20) {
      Canvas { ctx, size in
        let x = size.width / 2
        let y = size.height / 2
        var b = Brush()
        var g = WordBox(
          .init(x: x - 50, y: y), edge: 400, em: 20,
          ink: .init(repeating: scheme == .dark ? 0.95 : 0.07))
        g.period = .init(x: x - 33.2, y: y)
        b.origin = g
        b.g = g
        b.sendable = true
        b.palette = palette
        b.density = density
        b.set([Brush.Phase.speaking, .ready, .half, .sending, .undo][i], 0)
        if i == 4 {
          b.snapAt = 0
          b.snapFraction = 0.46
        }
        if i == 0 {
          b.begin(g)
          for step in 1...33 { b.frame(Double(step) * 0.05) }
        }
        b.frame(i == 4 ? 0.36 : i == 3 ? 0.12 : 1.7)
        for m in b.marks {
          let r = CGFloat(m.rect.z)
          let px = CGFloat(m.rect.x)
          let py = CGFloat(m.rect.y)
          let dot = Path(ellipseIn: CGRect(x: px - r, y: py - r, width: r * 2, height: r * 2))
          let color = Color(red: Double(m.ink.x), green: Double(m.ink.y), blue: Double(m.ink.z))
          ctx.fill(dot, with: .color(color.opacity(Double(m.ink.w))))
        }
      }.frame(width: 94, height: 54)
      Text(name).font(.system(size: 15)).foregroundStyle(.secondary)
    }
  }
}
struct Panel: View {
  @ObservedObject var desk: Desk
  @State private var over = false
  @Environment(\.colorScheme) var scheme
  @Environment(\.accessibilityReduceMotion) var still
  @Environment(\.accessibilityReduceTransparency) var opaque
  var body: some View {
    GeometryReader { geo in
      let width = min(geo.size.width * 0.7, 880.0)
      ZStack {
        Color(nsColor: .textBackgroundColor).opacity(opaque ? 1 : 0.972).ignoresSafeArea()
          .onTapGesture { desk.hideWindow?() }
        if desk.page == .help {
          HStack(spacing: min(52, geo.size.width / 32)) {
            Score(i: 0, name: "说", density: desk.density, palette: desk.palette)
            Score(i: 1, name: "等你", density: desk.density, palette: desk.palette)
            Score(i: 2, name: "收到一下", density: desk.density, palette: desk.palette)
            Score(i: 3, name: "两下，发", density: desk.density, palette: desk.palette)
            Score(i: 4, name: "三下或说「撤销」", density: desk.density, palette: desk.palette)
          }
        } else if !desk.hasAX || desk.hidError {
          HStack(spacing: 8) {
            Text(desk.hidError ? "允许读取对频键。" : "点麦需要看见光标，才知道字落在哪里。")
            WordButton(title: "允许") {
              if desk.hidError { desk.requestInput() } else { desk.requestAX() }
            }.underline()
          }.font(.system(size: 22))
        } else if desk.paused {
          WordButton(title: "恢复遥控") { desk.togglePause() }
        } else if desk.attached != 1 {
          VStack(spacing: 24) {
            Text(desk.attached > 1 ? "请只连接一个接收器。" : "用 USB 连上接收器。").foregroundStyle(.secondary)
            WordButton(title: "选择麦克风") { desk.showWindow?() }
          }.font(.system(size: 22))
        } else if !desk.live {
          WordButton(title: "启用遥控") { desk.allowExternal() }.font(.system(size: 24))
        } else if desk.page == .practice {
          LineEditor(desk: desk).frame(width: width, height: 158).offset(y: 55)
        }
        VStack {
          Spacer()
          HStack(spacing: 40) {
            if desk.page == .help {
              WordButton(title: "回到那一行") { desk.page = .practice }
            } else if desk.stage == .idle {
              WordButton(title: "看谱") { desk.page = .help }
              WordButton(title: "设置") { desk.showWindow?() }
            }
          }.font(.system(size: 15, weight: .medium))
            .opacity(over || desk.page != .practice ? 0.72 : 0)
            .frame(maxWidth: .infinity).frame(height: geo.size.height * 0.28)
            .contentShape(Rectangle()).onHover { over = $0 }
            .animation(still ? nil : .easeOut(duration: 0.21), value: over)
        }
      }.frame(width: geo.size.width, height: geo.size.height)
        .animation(still ? nil : .smooth(duration: 0.25), value: desk.page)
    }
  }
}
