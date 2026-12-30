import AppKit
import SwiftUI

final class PassivePanel: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

// The menu accepts clicks only over the controls. The wider, feathered backdrop
// has its own mouse-transparent window so a desktop click still goes through.
struct MenuPlacement {
  static let width: CGFloat = 310
  let controls: NSRect
  let haze: NSRect

  init(item: NSRect, display: NSRect, height: CGFloat) {
    let width = min(Self.width, display.width)
    let x = min(max(item.midX - width / 2, display.minX), display.maxX - width)
    let top = min(display.maxY, max(display.minY + height, item.minY))
    controls = NSRect(x: x.rounded(), y: (top - height).rounded(), width: width, height: height)
    // Keep the optical centre below the icon, even at the very edge of a display.
    haze = NSRect(
      x: controls.minX - 100, y: controls.minY - 104, width: width + 200, height: height + 104)
  }
}

private final class Haze: NSVisualEffectView {
  override init(frame: NSRect) {
    super.init(frame: frame)
    material = .popover
    blendingMode = .behindWindow
    state = .active
    isEmphasized = false
    setAccessibilityElement(false)
    updateMask()
  }

  required init?(coder: NSCoder) { fatalError() }

  func updateMask() {
    let size = bounds.size
    guard size.width > 0, size.height > 0 else { return }
    maskImage = NSImage(size: size, flipped: true) { rect in
      guard let ctx = NSGraphicsContext.current?.cgContext,
        let gradient = CGGradient(
          colorsSpace: CGColorSpaceCreateDeviceGray(),
          colors: [1, 1, 0.93, 0.44, 0.07, 0].map { CGColor(gray: 1, alpha: $0) } as CFArray,
          locations: [0, 0.62, 0.72, 0.83, 0.94, 1])
      else { return false }
      ctx.saveGState()
      ctx.translateBy(x: rect.midX, y: rect.height * 0.08)
      ctx.scaleBy(x: rect.width * 0.5, y: rect.height * 0.92)
      ctx.drawRadialGradient(
        gradient, startCenter: .zero, startRadius: 0, endCenter: .zero,
        endRadius: 1, options: [])
      ctx.restoreGState()
      return true
    }
  }
}

private final class MenuHost: NSHostingView<QuickSettings> {
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class MenuPanel: NSPanel {
  private let backdrop: PassivePanel
  private let haze: Haze
  private weak var button: NSStatusBarButton?
  private var mouseMonitor: Any?
  private var localMonitor: Any?
  private var observers: [NSObjectProtocol] = []
  private weak var desk: Desk?
  private var closing = false
  private var anchor: NSRect = .zero
  private var display: NSRect = .zero

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  init(desk: Desk, button: NSStatusBarButton) {
    self.desk = desk
    self.button = button
    let style: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]
    let frame = NSRect(x: 0, y: 0, width: MenuPlacement.width, height: QuickSettings.frontHeight)
    backdrop = PassivePanel(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
    haze = Haze(frame: frame)
    super.init(contentRect: frame, styleMask: style, backing: .buffered, defer: false)
    title = "点麦设置"
    for panel in [self as NSPanel, backdrop] {
      panel.isOpaque = false
      panel.backgroundColor = .clear
      panel.hasShadow = false
      panel.isReleasedWhenClosed = false
      panel.hidesOnDeactivate = false
      panel.animationBehavior = .none
      panel.level = .popUpMenu
      panel.collectionBehavior = [
        .transient, .moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle,
      ]
    }
    backdrop.ignoresMouseEvents = true
    backdrop.setAccessibilityElement(false)
    backdrop.contentView = haze
    let host = MenuHost(
      rootView: QuickSettings(desk: desk) { [weak self] height in
        self?.resize(to: height)
      })
    host.sizingOptions = []
    host.safeAreaRegions = []
    host.frame = frame
    contentView = host
    isMovable = false
  }

  private func resize(to height: CGFloat) {
    guard !closing, !display.isEmpty else { return }
    let p = MenuPlacement(item: anchor, display: display, height: height)
    setFrame(p.controls, display: false)
    backdrop.setFrame(p.haze, display: false)
    haze.updateMask()
  }

  private var underIcon: Bool {
    guard let button, let w = button.window else { return false }
    return w.convertToScreen(button.convert(button.bounds, to: nil)).contains(NSEvent.mouseLocation)
  }

  func open() {
    let mouse = NSEvent.mouseLocation
    let screen =
      NSScreen.screens.first { $0.frame.contains(mouse) }
      ?? button?.window?.screen ?? NSScreen.main
    guard let screen else {
      desk?.hideWindow?()
      return
    }
    display = screen.frame
    if let button, let window = button.window {
      anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
    }
    if anchor.isEmpty || !anchor.intersects(display) {
      anchor = NSRect(
        x: mouse.x, y: display.maxY - NSStatusBar.system.thickness,
        width: 1, height: NSStatusBar.system.thickness)
    }
    resize(to: QuickSettings.frontHeight)
    let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    if animate {
      alphaValue = 0
      backdrop.alphaValue = 0
    }
    addChildWindow(backdrop, ordered: .below)
    makeKeyAndOrderFront(nil)
    backdrop.order(.below, relativeTo: windowNumber)
    if animate {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.18
        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
        animator().alphaValue = 1
        backdrop.animator().alphaValue = 1
      }
    }
    let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
      guard let self, !self.underIcon else { return }
      self.desk?.hideWindow?()
    }
    localMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
      if let self, event.window !== self, event.window !== self.button?.window {
        self.desk?.hideWindow?()
      }
      return event
    }
    for (notifications, name) in [
      (NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification),
      (NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification),
      (NotificationCenter.default, NSApplication.didChangeScreenParametersNotification),
    ] {
      observers.append(
        notifications.addObserver(forName: name, object: nil, queue: .main) {
          [weak self] _ in self?.desk?.hideWindow?()
        })
    }
  }

  override func cancelOperation(_ sender: Any?) { desk?.hideWindow?() }

  override func sendEvent(_ event: NSEvent) {
    if event.type == .keyDown && event.keyCode == 53 {
      cancelOperation(nil)
      return
    }
    super.sendEvent(event)
  }

  func dismiss(animated: Bool) {
    guard !closing else { return }
    closing = true
    if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
    if let localMonitor { NSEvent.removeMonitor(localMonitor) }
    for observer in observers {
      NSWorkspace.shared.notificationCenter.removeObserver(observer)
      NotificationCenter.default.removeObserver(observer)
    }
    observers.removeAll()
    ignoresMouseEvents = true
    if isKeyWindow { resignKey() }
    let finish = { [self] in
      removeChildWindow(backdrop)
      backdrop.orderOut(nil)
      orderOut(nil)
      contentView = nil
    }
    if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      NSAnimationContext.runAnimationGroup(
        { context in
          context.duration = 0.13
          animator().alphaValue = 0
          backdrop.animator().alphaValue = 0
        }, completionHandler: finish)
    } else {
      finish()
    }
  }

  static func busyPulse() -> CAKeyframeAnimation {
    let pulse = CAKeyframeAnimation(keyPath: "opacity")
    pulse.values = [1, 0.32, 1]
    pulse.duration = 0.28
    return pulse
  }
}
