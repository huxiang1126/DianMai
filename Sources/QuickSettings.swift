import SwiftUI

private struct InkButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.contentShape(Rectangle())
      .opacity(enabled ? (configuration.isPressed ? 0.52 : 1) : 0.46)
  }
}

struct QuickSettings: View {
  enum Row { case main, palette, density, timing, more }
  static let frontHeight: CGFloat = 182
  @ObservedObject var desk: Desk
  let resize: (CGFloat) -> Void
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var still
  @State private var row = Row.main
  @State private var shade: Palette?
  @State private var amount: Density?
  @State private var preview: SampleTimer?

  private var dark: Bool { scheme == .dark }
  private var ink: Color { Color.primary }
  private var quiet: Color { ink.opacity(0.75) }
  private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
  private var height: CGFloat {
    if desk.page == .devices { return 276 }
    return row == .more ? 228 : Self.frontHeight
  }
  private var deviceName: String {
    if desk.selected == .first { return "DJI Mic 一代" }
    return String(desk.selected.port.model.dropLast(10))
  }
  private var header: String {
    if desk.paused { return "恢复遥控" }
    if !desk.hasAX { return "允许辅助功能" }
    if desk.hidError { return "允许读取对频键" }
    if desk.attached != 1 { return desk.attached > 1 ? "请只接一个接收器" : "选择麦克风" }
    if !desk.live { return "启用遥控" }
    return deviceName
  }
  private func headerAction() {
    if desk.paused {
      desk.togglePause()
    } else if !desk.hasAX {
      desk.requestAX()
    } else if desk.hidError {
      desk.requestInput()
    } else if desk.attached == 1 && !desk.live {
      desk.allowExternal()
    } else {
      go(.main)
      desk.devices()
    }
  }
  private func seconds(_ value: Double) -> String { String(format: "%g 秒", value) }

  private func tint(_ color: Palette) -> Color {
    switch color {
    case .ink: return ink
    case .tide:
      return dark
        ? Color(red: 0.36, green: 0.93, blue: 0.86) : Color(red: 0, green: 0.41, blue: 0.49)
    case .iris:
      return dark
        ? Color(red: 0.86, green: 0.66, blue: 1) : Color(red: 0.45, green: 0.24, blue: 0.65)
    case .amber:
      return dark
        ? Color(red: 1, green: 0.82, blue: 0.54) : Color(red: 0.55, green: 0.31, blue: 0.05)
    }
  }

  private func go(_ next: Row) {
    shade = nil
    amount = nil
    preview = nil
    row = next
  }
  private func play(_ duration: Double) {
    preview = SampleTimer(start: now, duration: duration)
  }
  private func back() {
    desk.endLesson()
    desk.page = .settings
    go(.main)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if desk.page == .devices {
        devices
      } else {
        HStack(spacing: 8) {
          Button(action: headerAction) {
            HStack(spacing: 5) {
              Image(systemName: desk.paused ? "pause" : "mic").font(.system(size: 13))
              Text(header).lineLimit(1).truncationMode(.middle)
            }.frame(height: 30)
          }.accessibilityLabel(desk.live && desk.ready ? "选择麦克风，当前为" + deviceName : header)
          Spacer(minLength: 6)
          Button {
            go(row == .more ? .main : .more)
          } label: {
            Image(systemName: row == .more ? "arrow.left" : "ellipsis")
              .font(.system(size: 16, weight: .medium)).frame(width: 34, height: 30)
          }
          .accessibilityLabel(row == .more ? "返回" : "更多设置与试写")
          .padding(.trailing, -8)
        }
        .font(.system(size: 13, weight: .medium)).foregroundStyle(quiet)
        if row == .more {
          advanced
        } else {
          sample
          HStack(spacing: 0) {
            if row != .main {
              Button {
                go(.main)
              } label: {
                Image(systemName: "chevron.left").font(.system(size: 12, weight: .medium))
                  .foregroundStyle(quiet).frame(width: 26, height: 36)
              }.padding(.leading, -8).accessibilityLabel("返回")
              Spacer(minLength: 4)
            }
            choices
          }.font(.system(size: 14, weight: .medium)).monospacedDigit()
            .frame(width: MenuSample.width, height: 36)
            .id(row)
            .transition(.opacity.combined(with: .offset(y: still ? 0 : -3)))
        }
      }
    }
    .buttonStyle(InkButtonStyle())
    .frame(width: MenuSample.width, alignment: .topLeading)
    .padding(.top, 17)
    .frame(width: MenuPlacement.width, height: height, alignment: .top)
    .frame(maxHeight: .infinity, alignment: .top)
    .animation(still ? nil : .easeOut(duration: 0.16), value: row)
    .onChange(of: height) { _, h in resize(h) }
  }

  private var sample: some View {
    Button {
      if preview?.running(at: now) == true { preview = nil } else { play(desk.hold) }
    } label: {
      Text(MenuSample.text)
        .font(.system(size: MenuSample.em, weight: .regular))
        .tracking(MenuSample.step - MenuSample.em)
        .foregroundStyle(ink)
        .frame(width: MenuSample.width, height: MenuSample.height, alignment: .leading)
        .overlay {
          SampleDust(
            style: .init(
              palette: shade ?? desk.palette, density: amount ?? desk.density,
              dynamic: desk.dynamics,
              dark: dark, still: still, timer: preview)
          )
          .allowsHitTesting(false).accessibilityHidden(true)
        }
    }.accessibilityLabel("让声音像丝带，预演发送倒计时，不会发送")
  }

  private func picker(_ next: Row, _ label: String, _ name: String, _ color: Color) -> some View {
    Button {
      go(next)
      if next == .timing { play(desk.hold) }
    } label: {
      HStack(spacing: 5) {
        Text(label).foregroundStyle(color)
        Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium)).foregroundStyle(
          quiet)
      }.frame(height: 36)
    }.accessibilityLabel(name + "，" + label)
  }

  private func option(
    _ label: String, _ selected: Bool, color: Color? = nil,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Text(label).fontWeight(selected ? .bold : .regular)
        .foregroundStyle(color ?? (selected ? ink : quiet))
        .frame(minWidth: 30, minHeight: 36)
    }.accessibilityAddTraits(selected ? .isSelected : [])
  }

  @ViewBuilder private var choices: some View {
    switch row {
    case .main:
      picker(.palette, desk.palette.rawValue, "颜色", tint(desk.palette))
      Spacer()
      picker(.density, desk.density.rawValue, "颗粒", ink)
      Spacer()
      picker(.timing, "等 " + seconds(desk.hold) + " 再发", "双按之后", ink)
    case .palette:
      ForEach(Palette.allCases, id: \.rawValue) { value in
        if value != Palette.allCases.first { Spacer(minLength: 4) }
        option(value.rawValue, value == desk.palette, color: tint(value)) {
          desk.choose(value)
          go(.main)
        }.onHover { over in
          guard row == .palette else { return }
          if over { shade = value } else if shade == value { shade = nil }
        }
      }
    case .density:
      ForEach(Density.allCases, id: \.rawValue) { value in
        if value != Density.allCases.first { Spacer(minLength: 4) }
        option(value.rawValue, value == desk.density) {
          desk.selectDensity(value)
          go(.main)
        }.onHover { over in
          guard row == .density else { return }
          if over { amount = value } else if amount == value { amount = nil }
        }
      }
    case .timing:
      ForEach(ReviewGate.durations, id: \.self) { value in
        if value != ReviewGate.durations.first { Spacer(minLength: 4) }
        option(seconds(value), value == desk.hold) {
          desk.selectHold(value)
          go(.main)
          play(value)
        }.onHover { if $0 && row == .timing { play(value) } }
      }
    case .more: EmptyView()
    }
  }

  private func setting(_ label: String, _ value: String, action: @escaping () -> Void) -> some View
  {
    Button(action: action) {
      HStack {
        Text(label)
        Spacer()
        Text(value).font(.system(size: 13)).foregroundStyle(quiet)
      }.frame(height: 35)
    }.accessibilityLabel(label + "，" + value)
  }
  private var advanced: some View {
    VStack(spacing: 0) {
      setting(
        "语音撤销",
        !desk.voiceEnabled ? "关" : !desk.hasMic ? "允许麦克风" : desk.modelReady ? "开" : "本地模型不可用"
      ) {
        if desk.voiceEnabled && !desk.hasMic {
          desk.requestMic()
        } else {
          desk.switchVoice(!desk.voiceEnabled)
        }
      }
      setting("颗粒动态", !desk.dynamics ? "缓慢飘动" : desk.hasMic ? "随声音" : "允许麦克风") {
        if desk.dynamics && !desk.hasMic { desk.requestMic() } else { desk.toggleDynamics() }
      }
      setting("提示音", desk.soundEnabled ? "开" : "关") { desk.toggleSound() }
      HStack(spacing: 0) {
        Button("试写") { desk.showPractice?() }.disabled(!desk.ready || !desk.live)
        Spacer()
        Button(desk.paused ? "恢复遥控" : "暂停遥控") { desk.togglePause() }
        Spacer()
        Button("退出点麦") { NSApp.terminate(nil) }
      }.font(.system(size: 13)).foregroundStyle(quiet).padding(.top, 16)
    }.font(.system(size: 14, weight: .medium)).padding(.top, 10)
  }

  private var devices: some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack {
        Button(action: back) {
          Label("麦克风", systemImage: "chevron.left").frame(height: 30)
        }.accessibilityLabel("返回设置")
        Spacer()
        if desk.training == nil {
          Button("重新检测") { desk.devices() }.foregroundStyle(quiet)
        }
      }.font(.system(size: 13))
      if let port = desk.training {
        Text(verbatim: port.label).fontWeight(.medium).lineLimit(2)
        if let binding = desk.learned {
          Button("使用这个按键") { desk.activate(binding) }
        } else {
          Text(desk.hint).foregroundStyle(quiet)
        }
        Button("取消") { desk.endLesson() }.padding(.top, 10)
      } else {
        let others = desk.ports.filter { $0 != .first }
        if desk.attached != 1 {
          Text(desk.attached > 1 ? "请只连接一个接收器。" : "请用 USB 连上接收器。")
            .foregroundStyle(quiet)
        }
        ScrollView {
          VStack(alignment: .leading, spacing: 10) {
            option("DJI Mic 一代", desk.selected == .first) { desk.activate(.first) }
            ForEach(others, id: \.self) { port in
              option("学习按键 · " + port.label, desk.selected.port == port) { desk.learn(port) }
            }
            if !desk.hint.isEmpty {
              Text(desk.hint).foregroundStyle(quiet)
            } else if others.isEmpty {
              Text("未发现其他 USB 控制接口。").font(.system(size: 13)).foregroundStyle(quiet)
            }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }.font(.system(size: 14)).frame(height: 230, alignment: .top)
  }
}
