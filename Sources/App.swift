import AppKit
import SwiftUI

final class StudioWindow: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
  var dismiss: (() -> Void)?
  override func cancelOperation(_ sender: Any?) { dismiss?() }
  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown && event.keyCode == 53 {
      dismiss?()
      return
    }
    super.sendEvent(event)
  }
}
final class PassivePanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}
@main final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
  let desk = Desk()
  var window: StudioWindow!
  var overlay: PassivePanel!
  var item: NSStatusItem!
  let ink = InkView(frame: .init(x: 0, y: 0, width: 250, height: 70))
  static func main() {
    let app = NSApplication.shared
    let delegate = App()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    let main = NSMenu()
    let sub = NSMenu()
    let edit = NSMenu()
    main.addItem(withTitle: "点麦", action: nil, keyEquivalent: "").submenu = sub
    sub.addItem(
      withTitle: "退出点麦", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    main.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
    for (label, act, key) in [
      ("撤销", "undo:", "z"), ("拷贝", "copy:", "c"), ("粘贴", "paste:", "v"), ("剪切", "cut:", "x"),
      ("全选", "selectAll:", "a"),
    ] {
      edit.addItem(withTitle: label, action: NSSelectorFromString(act), keyEquivalent: key)
    }
    NSApp.mainMenu = main
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.target = self
    item.button?.action = #selector(clicked)
    item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    let frame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
    window = StudioWindow(
      contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.isOpaque = false
    window.backgroundColor = .clear
    window.title = "点麦"
    window.hasShadow = false
    window.isReleasedWhenClosed = false
    window.hidesOnDeactivate = false
    window.delegate = self
    window.level = .floating
    window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
    let content = NSHostingView(rootView: Panel(desk: desk))
    content.safeAreaRegions = []
    content.sizingOptions = []
    content.frame = NSRect(origin: .zero, size: frame.size)
    window.contentView = content
    overlay = PassivePanel(
      contentRect: ink.bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    overlay.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 2)
    overlay.isOpaque = false
    overlay.backgroundColor = .clear
    overlay.ignoresMouseEvents = true
    overlay.hidesOnDeactivate = false
    overlay.hasShadow = false
    overlay.isReleasedWhenClosed = false
    overlay.collectionBehavior = [
      .canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle,
    ]
    overlay.contentView = ink
    desk.canvas = ink
    desk.status = { [weak self] in self?.update() }
    desk.showWindow = { [weak self] in self?.present() }
    desk.hideWindow = { [weak self] in self?.dismiss() }
    window.dismiss = desk.hideWindow
    desk.fallback = { [weak self] in
      guard let r = self?.item.button?.window?.frame else { return nil }
      let rect = WordBox.flip(r)
      return WordBox(.init(x: rect.midX, y: rect.maxY + 13), edge: rect.maxX + 62)
    }
    desk.connect()
    update()
    if !desk.live || !desk.hasAX || desk.hidError { present() }
  }
  func update() {
    let missing = !desk.ready
    let symbol = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
      NSColor.labelColor.setFill()
      for i in 0..<(missing ? 9 : 12) {
        let a = CGFloat(i) * CGFloat.pi / 6.0
        let p = NSPoint(x: 9 + cos(a) * 5.4, y: 9 + sin(a) * 5.4)
        NSBezierPath(ovalIn: NSRect(x: p.x - 0.91, y: p.y - 0.91, width: 1.82, height: 1.82)).fill()
      }
      return true
    }
    symbol.isTemplate = true
    item.button?.image = symbol
    item.button?.setAccessibilityLabel(missing ? "点麦，未就绪" : "点麦")
  }
  @objc func clicked() {
    if window.isVisible {
      dismiss()
    } else {
      present(NSApp.currentEvent?.type == .rightMouseUp ? .settings : .practice)
    }
  }
  func present(_ page: Page = .practice) {
    if desk.stage != .idle { desk.reset("已留稿", "", show: false) }
    if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
      ?? NSScreen.main
    {
      window.setFrame(screen.frame, display: false)
    }
    desk.endLesson()
    desk.page = page
    desk.panelVisible = true
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    if let e = desk.editor, page == .practice { window.makeFirstResponder(e) }
  }
  func dismiss(_ deactivate: Bool = true) {
    if desk.practice && desk.stage != .idle { desk.reset("已停止", "", show: false) }
    desk.endLesson()
    desk.panelVisible = false
    window.orderOut(nil)
    if deactivate { NSApp.deactivate() }
  }
  func windowDidResignKey(_ notification: Notification) {
    if desk.panelVisible && !desk.practice { dismiss(false) }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    present()
    return true
  }
  func applicationWillTerminate(_ notification: Notification) {
    ink.stopLink()
    desk.terminate()
  }
}
