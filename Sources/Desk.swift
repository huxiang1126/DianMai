import AVFoundation
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import IOKit.hid
import SwiftUI

enum Stage { case idle, speaking, settling, review }
enum Page { case home, help, settings, practice, devices }
final class Desk: NSObject, ObservableObject {
  @Published var page: Page = .home
  @Published var panelVisible = false
  @Published var stage: Stage = .idle
  @Published var message = "按一下对频键试写"
  @Published var detail = "试写区里的内容不会发出去"
  @Published var attached = 0
  @Published var hidError = false
  @Published var hasAX = false
  @Published var hasMic = false
  @Published var modelReady = false
  @Published var voiceEnabled = UserDefaults.standard.object(forKey: "voice") as? Bool ?? true
  @Published var live = UserDefaults.standard.bool(forKey: "enabledRemote")
  @Published var count = 0
  @Published var listening = false
  @Published var remaining = 0
  @Published var volume: Float = 0
  @Published var paused = false
  @Published var testResult = ""
  weak var canvas: InkView?
  var fallback: (() -> WordBox?)?
  private let meter = ReceiverAudio()
  private var metering = false
  private var meterStarted = false
  private var landingSpan: NSRange?
  private var firstBox: WordBox?
  private var followLast = 0.0, followRead = 0.0
  private var followChanges = 0
  private var followMeasured = false
  // Local QA only. Report visual checks as booleans, never the text, coordinates or levels.
  private var checkingFlow = false
  private var sixBoxes = false, sawLight = false, sawAccent = false
  @Published var density =
    Density(rawValue: UserDefaults.standard.string(forKey: "density") ?? "") ?? .regular
  func selectDensity(_ value: Density) {
    guard canConfigure else { return }
    density = value
    UserDefaults.standard.set(value.rawValue, forKey: "density")
  }
  @Published var palette =
    Palette(rawValue: UserDefaults.standard.string(forKey: "palette") ?? "") ?? .ink
  func choose(_ name: Palette) {
    guard canConfigure else { return }
    palette = name
    UserDefaults.standard.set(name.rawValue, forKey: "palette")
  }
  private var lastFrame = CGRect.zero
  private var lastGeometry = 0.0
  private var finishMark = Brush.Phase.off
  private var remote = Remote()
  @Published private(set) var selected = MicBinding.current
  @Published private(set) var ports: [MicPort] = []
  @Published private(set) var training: MicPort?
  @Published private(set) var learned: MicBinding?
  @Published private(set) var hint = ""
  private var lesson = MicLesson()
  private var expiry: Timer?
  private var silence: Timer?
  func devices() {
    guard canConfigure, !paused, panelVisible else { return }
    ports = MicPort.candidates()
    hint = ""
    page = .devices
  }
  func learn(_ port: MicPort) {
    guard !locked, !paused, stage == .idle, page == .devices, training == nil, panelVisible,
      ports.contains(port), MicPort.candidates().contains(port)
    else { return }
    lesson = MicLesson()
    learned = nil
    training = port
    attached = 0
    hint = "短按同一个对频键三次，每次松开。"
    let pending = MicBinding(port: port, signal: .init(id: 0, payload: [1]))
    remote.start(pending) { [weak self] value in
      guard let self, self.training == port,
        self.panelVisible, self.page == .devices, !self.locked
      else { return }
      self.lesson.accept(value, at: self.now)
      if self.lesson.failed {
        self.learned = nil
        DispatchQueue.main.async { [weak self] in
          guard self?.training == port else { return }
          self?.endLesson("按键不一致，请重试。")
        }
      } else if let key = self.lesson.ready, self.silence == nil {
        self.hint = "已收到三次。"
        self.silence = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) {
          [weak self] _ in
          guard let self, self.training == port, self.lesson.ready == key, self.attached == 1 else {
            return
          }
          self.learned = MicBinding(port: port, signal: key)
          self.hint = ""
        }
      } else if self.lesson.presses > 0 && self.lesson.presses < 3 {
        self.hint = "再按 \(3-self.lesson.presses) 次。"
      }
    }
    guard remote.error == 0 else {
      endLesson("无法读取这个接口。")
      return
    }
    expiry = Timer.scheduledTimer(withTimeInterval: 22, repeats: false) { [weak self] _ in
      self?.endLesson("没有确认按键，已恢复原设置。")
    }
  }
  func endLesson(_ message: String = "") {
    guard training != nil else { return }
    expiry?.invalidate()
    expiry = nil
    silence?.invalidate()
    silence = nil
    training = nil
    learned = nil
    lesson = MicLesson()
    remote.stop()
    hint = message
    attached = 0
    startHID()
    status?()
  }
  func activate(_ binding: MicBinding) {
    guard panelVisible, page == .devices, stage == .idle, !locked, !paused, binding.valid,
      binding == .first
        || binding == learned && attached == 1
          && MicPort.candidates().contains(binding.port)
    else { return }
    if binding != selected {
      live = false
      UserDefaults.standard.set(false, forKey: "enabledRemote")
    }
    selected = binding
    binding.save()
    if training != nil { endLesson() } else { startHID() }
    page = .settings
  }

  private let voice = CommandWindow()
  private var timer: Timer?
  private var lastCheck = 0.0, lastChange = 0.0, began = 0.0, endAt = 0.0, lastFocus = 0.0
  private var target: Target?
  private var startText: Insertion?
  private var review: Review?
  private var seen = ""
  private var fnDown = false
  private var lastGate = ""
  private var sawInput = false
  private var selectedRange: NSRange?
  private var actionID = UUID()
  private var manuallyStopped = false
  private var inputPID: pid_t = 0
  private var isTest = false
  var practice: Bool { isTest }
  @Published var pendingConfirmation = false
  private var pair = ReviewGate()
  @Published var sending = false
  @Published var holdingVoice = false
  private var voiceUntil = 0.0
  private var draining = false
  @Published var pairProgress: Double = 0

  private var locked = false
  private var activeMic = false
  private var busyUntil = 0.0
  // An external decision returns to .idle before the editor has applied it.
  // Leave the target, the controls and the countdown alone until that work is done.
  var canConfigure: Bool {
    stage == .idle && !locked && !fnDown && now >= busyUntil && training == nil
  }
  private var inPractice: Bool {
    panelVisible && page == .practice && NSApp.isActive && editor?.window?.isKeyWindow == true
  }
  var canBeginFromButton: Bool { !panelVisible || inPractice }
  weak var editor: NSTextView?

  var status: (() -> Void)?
  var showWindow: (() -> Void)?
  var showPractice: (() -> Void)?
  var hideWindow: (() -> Void)?
  private var now: Double { ProcessInfo.processInfo.systemUptime }
  @Published var hold = ReviewGate(
    duration: UserDefaults.standard.double(forKey: "hold")).duration
  @Published var soundEnabled = UserDefaults.standard.bool(forKey: "sound")
  @Published var dynamics = UserDefaults.standard.object(forKey: "meter") as? Bool ?? true
  func selectHold(_ duration: TimeInterval) {
    guard canConfigure, ReviewGate.durations.contains(duration) else { return }
    hold = duration
    UserDefaults.standard.set(hold, forKey: "hold")
  }
  func toggleSound() {
    guard canConfigure else { return }
    soundEnabled.toggle()
    UserDefaults.standard.set(soundEnabled, forKey: "sound")
  }
  func toggleDynamics() {
    guard canConfigure else { return }
    dynamics.toggle()
    UserDefaults.standard.set(dynamics, forKey: "meter")
    if dynamics && !hasMic { requestMic() }
  }
  var canSend: Bool {
    (target?.maySend == true || isTest)
      && startText?.before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true
  }
  var ready: Bool { training == nil && attached == 1 && !hidError && hasAX && !paused }

  // No audio, dictation, window titles, app names or contents in diagnostics.
  func trace(_ event: String) {
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      "Library/Logs/MicGo")
    try? FileManager.default.createDirectory(
      at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let dest = dir.appendingPathComponent("status.log")
    if !FileManager.default.fileExists(atPath: dest.path) {
      FileManager.default.createFile(
        atPath: dest.path, contents: nil, attributes: [.posixPermissions: 0o600])
    }
    if let out = try? FileHandle(forWritingTo: dest) {
      if let length = try? out.seekToEnd(), length > 64000 { try? out.truncate(atOffset: 0) }
      try? out.write(contentsOf: Data("\(Int(now)) \(event)\n".utf8))
      try? out.close()
    }
  }
  func connect() {
    remote.onPress = { [weak self] in self?.button() }
    remote.onConnection = { [weak self] n in
      guard let self else { return }
      self.attached = n
      if self.training != nil && n != 1 {
        DispatchQueue.main.async { [weak self] in self?.endLesson("请只连接一个接收器。") }
        return
      }
      self.trace("receiver \(n)")
      if n != 1 && self.stage != .idle { self.reset("接收器已断开", "不会发送内容") }
      self.status?()
    }
    voice.ready = { [weak self] in
      guard let self, self.stage == .review else { return }
      self.listening = true
      self.canvas?.brush.commands = true
      self.canvas?.brush.hearEnd = self.voiceUntil
      self.trace("command window open")
      self.displayReview()
    }
    voice.level = { [weak self] level in
      guard let self, self.stage == .review else { return }
      self.volume = level
      self.canvas?.brush.volume = Double(level)
      if self.sending, self.voice.inFlight, self.canvas?.brush.held == nil {
        self.canvas?.brush.held = self.now
        self.pair.uncertain()
        self.trace("cloud paused for voice")
      }
    }
    voice.finished = { [weak self] result, hasWords in
      guard let self, self.stage == .review else { return }
      self.listening = false
      self.canvas?.brush.commands = false
      self.volume = 0
      self.activeMic = false
      let drained = self.draining
      self.draining = false
      if result == .discard {
        self.act(.discard, byVoice: true)
      } else {
        self.trace(hasWords ? "different phrase" : "empty voice")
        if hasWords { self.pair.uncertain() }
        if !drained && self.voiceUntil - self.now > 1.0 { self.startVoice() }
        self.displayReview(hasWords ? (self.activeMic ? "请再说一遍" : "已留稿") : nil)
      }
    }
    voice.failed = { [weak self] in
      guard let self, self.stage == .review else { return }
      self.pair.uncertain()
      self.activeMic = false
      self.listening = false
      self.canvas?.brush.commands = false
      self.trace("command unavailable")
      self.displayReview("口令不可用，已留稿")
    }
    startHID()
    check()
    Task { @MainActor in
      self.modelReady = await LocalCommands.available()
      self.trace("offline model \(self.modelReady)")
    }
    let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
    RunLoop.main.add(t, forMode: .common)
    timer = t
    let w = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification]
    {
      w.addObserver(self, selector: #selector(suspend), name: name, object: nil)
    }
    for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
      w.addObserver(self, selector: #selector(resume), name: name, object: nil)
    }
    let d = DistributedNotificationCenter.default()
    d.addObserver(
      self, selector: #selector(suspend), name: NSNotification.Name("com.apple.screenIsLocked"),
      object: nil)
    d.addObserver(
      self, selector: #selector(resume), name: NSNotification.Name("com.apple.screenIsUnlocked"),
      object: nil)
  }
  @objc private func suspend() {
    locked = true
    if panelVisible { hideWindow?() }
    endLesson()
    reset("已暂停", "解锁后重新开始", show: false)
    remote.stop()
    attached = 0
  }
  @objc private func resume() {
    locked = false
    startHID()
  }
  func terminate() {
    reset("已停止", "", show: false)
    timer?.invalidate()
    remote.stop()
  }
  func startHID() {
    guard !locked, !paused, training == nil else { return }
    attached = 0
    remote.start()
    hidError = remote.error != 0
    trace("HID open \(remote.error)")
  }
  func check() {
    let ax = AXIsProcessTrusted()
    let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    let changed = ax != hasAX || mic != hasMic
    if changed { trace("permissions AX \(ax) microphone \(mic)") }
    if hasAX && !ax && stage != .idle { reset("需要辅助功能", "已停止遥控") }
    if ax && !hasAX && hidError { startHID() }
    if ax != hasAX { hasAX = ax }
    if mic != hasMic { hasMic = mic }
    if !mic && activeMic {
      stopVoice()
      displayReview("口令已关闭")
    }
    if changed { status?() }
  }
  func requestAX() {
    if !AXIsProcessTrusted() {
      let opts = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
      _ = AXIsProcessTrustedWithOptions(opts)
      openSetting("Accessibility")
    }
  }
  func requestInput() {
    _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
    openSetting("ListenEvent")
  }
  func openSetting(_ page: String) {
    if let url = URL(
      string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + page)
    {
      NSWorkspace.shared.open(url)
    }
  }
  func requestMic() {
    if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
      AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
        DispatchQueue.main.async { self?.check() }
      }
    } else if !hasMic {
      openSetting("Microphone")
    }
  }
  func switchVoice(_ v: Bool) {
    voiceEnabled = v
    UserDefaults.standard.set(v, forKey: "voice")
    if !v {
      stopVoice()
      if stage == .review { displayReview() }
    } else if !hasMic {
      requestMic()
    }
  }
  func togglePause() {
    paused.toggle()
    if paused {
      reset("已暂停", "接收器按键已交还系统", show: false)
      remote.stop()
      attached = 0
    } else {
      startHID()
      reset("先在这里试一句", "试写区里的内容不会发出去", show: false)
    }
    status?()
  }
  func allowExternal() {
    guard stage == .idle, ready else { return }
    live = true
    UserDefaults.standard.set(true, forKey: "enabledRemote")
    hideWindow?()

    status?()
  }
  func button() {
    guard !paused, !locked, training == nil, attached == 1, !hidError else { return }
    // A nonactivating menu can be visible while Codex is still frontmost.
    // Only the explicit practice editor accepts a new session inside this app.
    if stage == .idle && !canBeginFromButton { return }
    if selected != .first && Receiver.audio(for: selected.port) == nil {
      if stage != .idle { reset("麦克风已断开", "不发送") }
      return
    }
    count += 1
    trace("press \(stage)")
    guard now >= busyUntil else { return }
    if !AXIsProcessTrusted() {
      showWindow?()
      message = "收到第 \(count) 次按键"
      detail = "允许辅助功能后，可以控制微信输入法"
      return
    }
    switch stage {
    case .idle: start()
    case .speaking:
      manuallyStopped = true
      finish()
    case .settling: detail = "请等文字稳定后再按两下"
    case .review:
      let time = now
      if pair.pending { trace("review gap ms \(Int((time-pair.last)*1000))") }
      switch pair.tap(at: time) {
      case .first:
        pendingConfirmation = true
        pairProgress = 1
        if canSend { canvas?.brush.set(.half, time) }
        trace("review 1")
      case .countdown:
        sending = true
        pairProgress = 1
        if canSend {
          canvas?.brush.held = nil
          canvas?.brush.set(.sending, time)
        }
        trace("review 2 waiting for possible undo")
        voiceUntil = max(voiceUntil, now + 4.6)
        canvas?.brush.hearEnd = voiceUntil
        if !activeMic { startVoice() }
      case .undo:
        snap()
        trace("review 3 undo")
        act(.discard)
        return
      default: return
      }
      displayReview()
    }
  }
  private func startVoice() {
    guard stage == .review, voiceEnabled, modelReady, hasMic, !activeMic, voiceUntil > now else {
      return
    }
    activeMic = true
    draining = false
    remaining = Int(ceil(voiceUntil - now))
    voice.start()
  }
  private func start() {
    guard let pid = WeType.process else {
      reset("微信输入法未运行", "请切换到微信输入法")
      return
    }
    guard WeType.safeModifiers, !WeType.recording(pid) else {
      reset("请先结束当前语音", "松开键盘上的修饰键后重试")
      return
    }
    isTest = inPractice
    trace(isTest ? "session practice" : "session other app")
    if isTest, let e = editor {
      e.window?.makeFirstResponder(e)
      if !testResult.isEmpty {
        e.string = ""
        testResult = ""
      }
      guard e.selectedRange().length == 0 else {
        reset("先取消文字选中", "保留原有文字")
        return
      }
      startText = Insertion(before: e.string, caret: e.selectedRange().location)
    } else {
      guard live else {
        showWindow?()
        return
      }
      guard let a = NSWorkspace.shared.frontmostApplication, let t = Target(application: a) else {
        reset("请先点进输入框", "不操作密码框、已选中的文字或无法核对的窗口")
        return
      }
      target = t
      startText = t.insertion
      trace(
        "target \(t.classification) empty=\(t.insertion.before.isEmpty) line=\(t.insertion.before.first?.isNewline == true) caret0=\(t.insertion.caret==0)"
      )
    }
    inputPID = pid
    stage = .speaking
    began = now
    lastFocus = now
    seen = startText?.before ?? ""
    sawInput = false
    actionID = UUID()
    manuallyStopped = false
    fnDown = true
    landingSpan = nil
    lastFrame = .zero
    checkingFlow = FileManager.default.fileExists(
      atPath: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/MicGo/check-flow").path)
    sixBoxes = false
    sawLight = false
    sawAccent = false
    followChanges = 0
    followMeasured = false
    followLast = 0
    followRead = 0
    firstBox = locate(nil, span: nil)
    if let g = firstBox {
      lastFrame = g.viewport
      canvas?.begin(g)
      canvas?.brush.hold = hold
      canvas?.brush.palette = palette
      canvas?.brush.density = density
    }
    WeType.functionKey(true)
    message = "准备中"
    detail = "看到微信语音条再开口"
    showState()
  }
  private func endHotkey() {
    if fnDown {
      WeType.functionKey(false)
      fnDown = false
    }
  }
  private func finish() {
    guard stage == .speaking else { return }
    endHotkey()
    stopMeter()
    if !manuallyStopped {
      reset("微信收音已结束", "这次保留文字，不代发")
      return
    }
    guard sameField() else {
      reset("焦点已变", "保留草稿，不发送")
      return
    }
    trace("speech tracking measured=\(followMeasured) multiple=\(followChanges>1)")
    if checkingFlow {
      trace("flow live six=\(sixBoxes) light=\(sawLight) accent=\(sawAccent)")
    }
    lastGate = ""
    stage = .settling
    endAt = now
    canvas?.brush.stop = endAt
    canvas?.brush.set(.gathering, endAt)
    lastChange = now
    seen = value() ?? ""
    if let start = startText, let first = firstBox, let c = canvas, !seen.isEmpty {
      trail(seen, from: start, first: first, changed: true, on: c)
    }
    message = "整理中"
    detail = "文字稳定后再确认"
    showState()
  }
  private func sameField() -> Bool {
    if isTest { return inPractice && editor?.window?.firstResponder === editor }
    return target?.matches() == true
  }
  private func value() -> String? {
    isTest ? (sameField() ? editor?.string : nil) : target?.value()
  }
  private func getRange() -> NSRange? {
    if isTest { return editor?.selectedRange() }
    return target.flatMap { Target.range($0.field) }
  }
  // During speech take geometry only from the verified insertion, never infer its
  // length from time or audio. Count updates without logging text or coordinates.
  private func followSpeech() {
    let t = now
    guard sawInput, t - followLast >= 0.073, let first = firstBox, let start = startText,
      let c = canvas
    else { return }
    followLast = t
    guard let text = value() else { return }
    let changed = !text.utf16.elementsEqual(seen.utf16)
    guard changed || t - followRead >= 0.24 else { return }
    seen = text
    followRead = t
    trail(text, from: start, first: first, changed: changed, on: c)
  }
  // 只读几何：末尾几个字的框交给颗粒。不碰 seen，不影响文字是否稳定的判断
  private func trail(
    _ text: String, from start: Insertion, first: WordBox, changed: Bool, on c: InkView
  ) {
    let t = now
    guard let span = start.insertedRange(after: text),
      let words = WordBox.lastWords(text, in: span)
    else {
      if c.brush.followed && text.utf16.elementsEqual(start.before.utf16) {
        c.brush.track(first)
        c.move(to: first)
      }
      return
    }
    let pos: WordBox?
    if isTest, let editor {
      pos = WordBox.liveEditor(editor, words: words.range, first: first)
    } else {
      pos = target?.placement(text, range: words.range, follow: first)
    }
    guard let pos else { return }
    if changed { followChanges += 1 }
    if !followMeasured {
      followMeasured = true
      trace("live glyph measured while speaking")
    }
    if !changed && c.brush.followed && pos.origin == c.brush.origin.origin
      && pos.viewport == c.brush.origin.viewport
    {
      return
    }
    let dy = pos.viewport.minY - c.brush.origin.viewport.minY
    let previousRow = checkingFlow && dy < -1 ? c.brush.thought.grains.first?.row : nil
    c.brush.words(pos, total: words.total, at: t)
    if checkingFlow {
      if !sixBoxes, pos.tail.count == 6, Set(pos.tail.map { $0.1.origin }).count == 6 {
        sixBoxes = true
        trace("flow six distinct boxes during \(stage)")
      }
      if let previousRow, let row = c.brush.thought.grains.first?.row {
        trace("flow field rose; grain shifted=\(abs(row - previousRow - dy) < 1.1)")
      }
    }
    c.move(to: pos)
  }
  private func tick() {
    if now - lastCheck > 1.0 {
      if stage != .idle && selected != .first && Receiver.audio(for: selected.port) == nil {
        reset("麦克风已断开", "不会发送内容")
        return
      }
      lastCheck = now
      check()
    }
    guard !locked, stage != .idle else { return }
    guard attached == 1,
      NSRunningApplication(processIdentifier: inputPID)?.bundleIdentifier == WeType.bundle
    else {
      reset("设备或输入法已断开", "不发送")
      return
    }
    if stage == .speaking {
      if WeType.recording(inputPID) {
        if !sawInput {
          sawInput = true
          canvas?.brush.open = now
          canvas?.brush.set(.speaking, now)
          trace("WeType capture began")
          startMeter()
          message = "正在听"
          detail = "说完再按一下"
          showState()
        }
      } else if sawInput && now - began > 0.8 {
        trace("WeType stopped")
        finish()
        return
      } else if !sawInput && now - began > 3.2 {
        endHotkey()
        if let v = value(), v != startText?.before {
          finish()
          return
        }
        reset("没有检测到微信收音", "确认微信输入法已启用，检查快捷键和麦克风")
        return
      }
      if now - began >= 300 {
        endHotkey()
        reset("本轮已到五分钟", "已停止收音，保留输入框内容")
        return
      }
      if sameField() {
        lastFocus = now
        followSpeech()
      } else if now - lastFocus > 0.65 {
        reset("已切换窗口", "本次只留文字")
        return
      }
      return
    }
    guard let current = value() else {
      reset("输入框已变", "不发送，也不撤销")
      return
    }
    if stage == .settling {
      let valid = startText?.insertedRange(after: current) != nil
      let marker = getRange()
      let micBusy = WeType.recording(inputPID)
      let gate =
        "settle changed=\(current != startText?.before) inserted=\(valid) caret=\(marker?.length == 0) busy=\(micBusy)"
      if gate != lastGate {
        trace(gate)
        lastGate = gate
      }
      let contentChanged = !current.utf16.elementsEqual(seen.utf16)
      if contentChanged && landingSpan != nil {
        landingSpan = nil
        canvas?.brush.set(.gathering, endAt)
      }
      if contentChanged, let start = startText, let first = firstBox, let c = canvas {
        trail(current, from: start, first: first, changed: true, on: c)  // 停下之后才到的那几个字
      }
      if contentChanged || marker != selectedRange || micBusy {
        selectedRange = marker
        seen = current
        lastChange = now
      }
      if SettleWindow.expired(elapsed: now - endAt, quiet: now - lastChange) {
        busyUntil = now + 1.5
        reset(current == startText?.before ? "未检测到新文字" : "请核对原稿", "保留现有内容，不代发")
        return
      }
      let stableAt = max(endAt + (isTest ? 3.1 : 2.05), lastChange + 1.35)
      if now - endAt >= Brush.gather && now - lastChange > 0.22 && valid && !micBusy,
        let span = startText?.insertedRange(after: current)
      {
        if landingSpan != span {
          landingSpan = span
          if let box = locate(current, span: span) {
            trace("land measured=\(box.measured>0) ink=\(box.hasColor)")
            lastFrame = box.viewport
            canvas?.move(to: box)
          }
          canvas?.brush.landed = now
          canvas?.brush.sendable = canSend
          canvas?.brush.set(.landing, now)
        }
        canvas?.brush.ready = stableAt
      } else if landingSpan != nil && (!valid || micBusy) {
        landingSpan = nil
        canvas?.brush.set(.gathering, endAt)
      }
      guard now >= stableAt, landingSpan != nil, !micBusy,
        let start = startText, valid,
        let r = marker, r.length == 0
      else { return }
      selectedRange = r
      pair = ReviewGate(duration: hold)
      pendingConfirmation = false
      stage = .review
      canvas?.brush.set(.ready, now)
      canvas?.brush.ready = now
      review = Review(insertion: start, draft: current, time: now)
      trace("draft stable; practice \(isTest); sendable \(canSend)")
      voiceUntil = now + Review.listenLimit
      startVoice()
      displayReview()
    } else if stage == .review, let r = review {
      guard current.utf16.elementsEqual(r.draft.utf16), getRange() == selectedRange,
        !WeType.recording(inputPID)
      else {
        trace(
          "review invalidated text=\(current != r.draft) caret=\(getRange() != selectedRange) inputMic=\(WeType.recording(inputPID))"
        )
        reset("文字或光标已变", "不再操作这段内容")
        return
      }
      if now - lastGeometry > 0.16 {
        lastGeometry = now
        let viewport = target?.frame
        if let frame = viewport, frame != lastFrame, let span = landingSpan,
          let box = locate(current, span: span)
        {
          lastFrame = box.viewport
          canvas?.move(to: box, scrolled: true)
        }
      }
      guard now - r.time < Review.buttonLimit else {
        finishMark = .fade
        reset("已留在输入框", "没有发送")
        return
      }
      if pair.pending {
        pairProgress = max(
          0, 1 - (now - pair.last) / (pair.sending ? pair.duration : ReviewGate.pairWindow))
        let wasSecond = pair.sending
        switch pair.advance(at: now, voiceInFlight: activeMic && voice.inFlight) {
        case .listen:
          if !holdingVoice {
            holdingVoice = true
            displayReview()
          }
        case .send:
          sending = false
          pendingConfirmation = false
          holdingVoice = false
          if canSend {
            act(.send, byVoice: false)
            return
          }
          displayReview("这里不代发，已留稿")
        case .retain:
          sending = false
          pendingConfirmation = false
          holdingVoice = false
          if wasSecond { snap() }
          canvas?.brush.held = nil
          if canSend { canvas?.brush.set(.retract, now) }
          trace("no send")
          displayReview(wasSecond ? "没有发送，已留稿" : "只收到一下，已留稿")
        default: break
        }
      }
      if activeMic {
        if now >= voiceUntil && voice.inFlight && !draining {
          draining = true
          voice.finishPhrase()
          listening = false
          canvas?.brush.commands = false
          voiceUntil = now + 1.6
          displayReview("核对口令")
        } else if now >= voiceUntil {
          trace("voice timeout")
          stopVoice()
          displayReview("已停听，草稿还在")
        } else {
          remaining = Int(ceil(voiceUntil - now))
        }
      }
    }
  }
  private func displayReview(_ title: String? = nil) {
    if holdingVoice || (pair.unclearVoice && sending) {
      message = "正在核对口令"
      detail = "不确定就留稿，按第三下撤销"
    } else if sending {
      message = canSend ? "即将发送" : "再按一下撤销"
      detail = listening ? "再按一下，或直接说「撤销」" : "再按一下撤销"
    } else if pendingConfirmation {
      message = canSend ? "再按一下准备发送" : "再按两下撤销"
      detail = listening ? "也可以直接说「撤销」" : "只按一下会保留草稿"
    } else {
      message = title ?? (canSend ? "等你确认" : "保留草稿")
      if !canSend {
        detail = listening ? "按三下或说「撤销」 · 这里不代发" : "这里只留稿，按三下撤销"
      } else if listening {
        detail = "按两下发送 · 按三下或说「撤销」"
      } else {
        detail = "按两下发送 · 按三下撤销"
      }
    }
    showState()
  }
  private func showState() {
    announce(message)
    status?()
  }
  private func stopVoice() {
    canvas?.brush.commands = false
    voice.stop()
    draining = false
    listening = false
    activeMic = false
    remaining = 0
    volume = 0
  }
  func undo() { act(.discard) }
  private func act(_ action: Decision, byVoice: Bool = false) {
    guard selected == .first || Receiver.audio(for: selected.port) != nil else {
      reset("麦克风已断开", "不发送")
      return
    }
    guard stage == .review, let r = review, !(byVoice && action == .send) else { return }
    if action == .send && !canSend {
      displayReview("这里仅支持留稿或撤销")
      return
    }
    guard let current = value(),
      r.permits(
        action, at: now, voice: byVoice, observed: current,
        sameTarget: sameField(), sendable: canSend, voiceDeadline: voiceUntil),
      selectedRange == getRange(),
      WeType.safeModifiers, !WeType.recording(inputPID)
    else {
      reset("确认未生效", "保留当前文字")
      return
    }
    stopVoice()
    if action == .discard && sending && byVoice { snap() }
    finishMark = action == .send ? .sent : .undo
    if soundEnabled { NSSound(named: "Tink")?.play() }
    let practice = isTest
    let label = byVoice ? "语音" : "按键"
    let t = target
    if practice {
      if action == .discard { editor?.string = r.insertion.before }
      testResult = action == .send ? "已模拟发送 · 没有发到外部" : "已撤销这次输入"
      trace("practice \(action) voice=\(byVoice)")
      reset(testResult, "\(label)确认成功，再按可重新试写", show: false)
      if action == .send {
        editor?.string = ""
        let token = actionID
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.46) { [weak self] in
          if self?.actionID == token, self?.page == .practice { self?.hideWindow?() }
        }
      }
    } else if let t {
      trace("external decision \(action) voice=\(byVoice)")
      let micID = inputPID
      let startTime = now
      reset(action == .send ? "准备发送" : "正在撤销", "", show: false)
      let token = actionID
      busyUntil = now + 1.2
      Task { @MainActor [weak self] in
        guard let self else { return }
        func allowed() -> Bool {
          self.actionID == token && self.stage == .idle && !self.locked && !self.paused
            && self.attached == 1 && self.now - startTime < 1
            && self.now - r.time < Review.buttonLimit && WeType.safeModifiers
            && !WeType.recording(micID)
        }
        guard allowed() else { return }
        let ok: Bool
        if action == .send {
          ok = t.send(review: r)
        } else {
          ok = await t.undo(review: r, allowed: allowed, log: self.trace)
        }
        guard self.actionID == token, self.stage == .idle else { return }
        if !ok {
          self.message = "未执行，已保留"
          self.trace("operation stopped")
          self.announce(self.message)
          return
        }
        try? await Task.sleep(nanoseconds: 470_000_000)
        guard self.actionID == token, self.stage == .idle else { return }
        let v = t.value()
        if action == .discard {
          self.message = v == r.insertion.before ? "已撤销" : "请检查是否已撤销"
        } else {
          self.message = v?.isEmpty == true ? "已确认" : "已按回车，请核对结果"
        }
        self.trace("postcheck · " + self.message)
        self.detail = ""
        self.announce(self.message)
      }
      return
    }
    busyUntil = now + 0.85
  }
  private func announce(_ text: String) {
    guard NSWorkspace.shared.isVoiceOverEnabled, let canvas else { return }
    NSAccessibility.post(
      element: canvas, notification: .announcementRequested,
      userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
  }
  private func locate(_ draft: String?, span: NSRange?) -> WordBox? {
    if isTest, let editor { return WordBox.editor(editor, span: span) }
    return target?.placement(draft, range: span) ?? fallback?()
  }
  private func snap() {
    let t = now
    guard let c = canvas else { return }
    c.brush.snapAt = t
    c.brush.snapFraction = max(0, 1 - ((c.brush.held ?? t) - c.brush.since) / hold)
  }
  private func startMeter() {
    guard hasMic, dynamics, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
      return
    }
    let id = actionID
    metering = true
    canvas?.brush.live = true
    meterStarted = false
    meter.start(
      onFrame: { _ in },
      meter: { [weak self] _, fresh in
        let arrived = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async {
          guard let self, self.actionID == id, self.metering, self.stage == .speaking else {
            return
          }
          self.canvas?.brush.hear(fresh, arrived: arrived)
          if self.checkingFlow, let sample = self.canvas?.brush.thought.grains.last,
            sample.born >= arrived
          {
            if sample.loud > 0.1 && sample.loud < 0.55 { self.sawLight = true }
            if sample.hit > 0.1 { self.sawAccent = true }
          }
          if !self.meterStarted && WeType.recording(self.inputPID) {
            self.trace("level + WeType active")
            self.meterStarted = true
          }
        }
      },
      failure: { [weak self] _ in
        DispatchQueue.main.async {
          guard let self, self.actionID == id else { return }
          self.trace("level unavailable")
          self.stopMeter()
        }
      }, ready: {})
  }
  private func stopMeter() {
    if metering {
      metering = false
      canvas?.brush.live = false
      meter.stop { _ in }
    }
  }
  func reset(_ title: String, _ subtitle: String, show: Bool = true) {
    trace("idle · " + title)
    let wasTest = isTest
    stopMeter()
    canvas?.finish(finishMark)
    finishMark = .off
    endHotkey()
    stopVoice()
    pair = ReviewGate()
    pendingConfirmation = false
    pairProgress = 0
    sending = false
    holdingVoice = false
    voiceUntil = 0
    stage = .idle
    review = nil
    target = nil
    startText = nil
    firstBox = nil
    seen = ""
    isTest = false
    selectedRange = nil
    actionID = UUID()
    inputPID = 0
    message = title
    detail = subtitle
    status?()
    if show && !wasTest { announce(title) }
  }
}
