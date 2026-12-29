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
        if desk.page == .devices {
          devices
        } else if desk.page == .settings {
          settings
        } else if desk.page == .help {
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
            WordButton(title: "选择麦克风") { desk.devices() }
          }.font(.system(size: 22))
        } else if !desk.live {
          WordButton(title: "启用遥控") { desk.allowExternal() }.font(.system(size: 24))
        } else {
          LineEditor(desk: desk).frame(width: width, height: 158).offset(y: 55)
        }
        VStack {
          Spacer()
          HStack(spacing: 40) {
            if desk.page == .devices {
              WordButton(title: "返回设置") {
                desk.endLesson()
                desk.page = .settings
              }
            } else if desk.page == .settings || desk.page == .help {
              WordButton(title: "回到那一行") { desk.page = .practice }
            } else if desk.stage == .idle {
              WordButton(title: "看谱") { desk.page = .help }
              WordButton(title: "设置") { desk.page = .settings }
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
  var devices: some View {
    VStack(spacing: 23) {
      if let active = desk.training {
        Text(verbatim: active.label).foregroundStyle(.secondary)
        if let binding = desk.learned {
          WordButton(title: "使用这个按键") { desk.activate(binding) }
        } else {
          Text(desk.hint)
        }
        WordButton(title: "取消") { desk.endLesson() }.font(.system(size: 16))
      } else {
        WordButton(title: "DJI Mic 一代") { desk.activate(.first) }
          .underline(desk.selected == .first)
        ForEach(desk.ports.filter { $0 != .first }, id: \.self) { port in
          WordButton(title: "学习按键 · " + port.label) { desk.learn(port) }
            .underline(desk.selected.port == port)
        }
        if !desk.hint.isEmpty {
          Text(desk.hint).foregroundStyle(.secondary)
        } else if desk.ports.filter({ $0 != .first }).isEmpty {
          Text("未发现其他带 USB 控制接口的麦克风。").foregroundStyle(.secondary)
        }
        WordButton(title: "重新检测") { desk.devices() }.font(.system(size: 16))
      }
    }.font(.system(size: 21))
  }
  var settings: some View {
    VStack(spacing: 24) {
      HStack(spacing: 0) {
        Text("两下之后等 ").foregroundStyle(.secondary)
        WordButton(title: String(format: "%g 秒", desk.hold)) { desk.advanceHold() }
        Text(" 再发。只在 Codex 空白输入框里发。").foregroundStyle(.secondary)
      }
      HStack(spacing: 0) {
        WordButton(title: desk.soundEnabled ? "轻轻出声" : "不出声") {
          desk.soundEnabled.toggle()
          UserDefaults.standard.set(desk.soundEnabled, forKey: "sound")
        }
        Text("，").foregroundStyle(.secondary)
        WordButton(
          title: desk.voiceEnabled && desk.hasMic ? "听得懂「撤销」" : desk.voiceEnabled ? "允许麦克风" : "只认按键"
        ) {
          if desk.voiceEnabled && !desk.hasMic {
            desk.requestMic()
          } else {
            desk.switchVoice(!desk.voiceEnabled)
          }
        }
        Text("，").foregroundStyle(.secondary)
        WordButton(title: desk.dynamics ? "颗粒随声音散开" : "颗粒缓慢飘动") {
          desk.dynamics.toggle()
          UserDefaults.standard.set(desk.dynamics, forKey: "meter")
        }
        Text("。").foregroundStyle(.secondary)
      }
      HStack(spacing: 24) {
        ForEach(Palette.allCases, id: \.rawValue) { shade in
          let ink = SIMD3<Float>(repeating: scheme == .dark ? 0.96 : 0.07)
          let cols = shade.colors(ink).prefix(2).map {
            Color(red: Double($0.x), green: Double($0.y), blue: Double($0.z))
          }
          Button {
            desk.choose(shade)
          } label: {
            Text(shade.rawValue).underline(desk.palette == shade)
              .foregroundStyle(
                LinearGradient(colors: cols, startPoint: .leading, endPoint: .trailing))
          }.buttonStyle(.plain).focusEffectDisabled()
            .accessibilityAddTraits(desk.palette == shade ? .isSelected : [])
        }
      }.font(.system(size: 19, weight: .medium))
      HStack(spacing: 21) {
        Text("颗粒").foregroundStyle(.secondary)
        ForEach(Density.allCases, id: \.rawValue) { value in
          Button {
            desk.selectDensity(value)
          } label: {
            Text(value.rawValue).foregroundStyle(desk.density == value ? .primary : .secondary)
              .underline(desk.density == value)
          }.buttonStyle(.plain).focusEffectDisabled()
            .accessibilityLabel("颗粒" + value.rawValue)
            .accessibilityAddTraits(desk.density == value ? .isSelected : [])
        }
      }.font(.system(size: 19, weight: .medium))
      HStack(spacing: 30) {
        if !desk.paused {
          WordButton(title: desk.selected == .first ? "DJI Mic 一代" : "麦克风") { desk.devices() }
        }
        WordButton(title: desk.paused ? "恢复遥控" : "暂停遥控") { desk.togglePause() }
        WordButton(title: "退出点麦") { NSApp.terminate(nil) }
      }.font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 28)
    }.font(.system(size: 23))
  }
}
