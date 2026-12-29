import AppKit
import ApplicationServices
import Carbon.HIToolbox

final class Target {
  // Retained only during one operation. The text is never logged or put on the pasteboard.
  let pid: pid_t
  let bundle: String
  let app, window, field: AXUIElement
  let insertion: Insertion
  let windowTitle: String?
  var maySend: Bool {
    bundle == "com.openai.codex" && Self.string(field, kAXRoleAttribute) == "AXTextArea"
  }
  private static func read(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
  }
  static func string(_ e: AXUIElement, _ name: String) -> String? { read(e, name) as? String }
  static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
    guard let result = read(e, name), CFGetTypeID(result) == AXUIElementGetTypeID() else {
      return nil
    }
    return (result as! AXUIElement)
  }
  static func range(_ e: AXUIElement) -> NSRange? {
    var range = CFRange()
    guard let attr = read(e, kAXSelectedTextRangeAttribute),
      CFGetTypeID(attr) == AXValueGetTypeID(),
      AXValueGetValue(attr as! AXValue, .cfRange, &range), range.location >= 0, range.length >= 0
    else { return nil }
    return NSRange(location: range.location, length: range.length)
  }
  private static func content(_ e: AXUIElement, codex: Bool, caret: Int?) -> String? {
    let raw = string(e, kAXValueAttribute)
    guard codex else { return raw }
    let count = (read(e, kAXNumberOfCharactersAttribute) as? NSNumber)?.intValue
    if let n = count, n > 0, n <= 32000, raw?.isEmpty != false || raw?.utf16.count != n {
      var range = CFRange(location: 0, length: n)
      if let req = AXValueCreate(.cfRange, &range) {
        var reply: CFTypeRef?
        if AXUIElementCopyParameterizedAttributeValue(
          e, kAXStringForRangeParameterizedAttribute as CFString, req, &reply) == .success,
          let v = reply as? String, v.utf16.count == n
        {
          if raw?.isEmpty != false || raw == "\n" || raw == string(e, kAXPlaceholderValueAttribute)
          {
            return Composer.text(v, codex: true, caret: caret)
          }
        }
      }
    }
    guard let raw else { return nil }
    if raw.isEmpty && (count ?? 0) > 0 { return nil }
    if count == 0 && caret == 0 && raw == string(e, kAXPlaceholderValueAttribute) { return "" }
    return Composer.text(raw, codex: true, caret: caret)
  }
  var classification: String {
    if bundle != "com.openai.codex" { return "other" }
    return maySend ? "composer" : "alternate"
  }
  init?(application: NSRunningApplication) {
    guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(), let id = application.bundleIdentifier,
      application.processIdentifier != getpid()
    else { return nil }
    let proc = application.processIdentifier
    let a = AXUIElementCreateApplication(proc)
    AXUIElementSetMessagingTimeout(a, 0.23)
    if id == "com.openai.codex" && Self.element(a, kAXFocusedUIElementAttribute) == nil {
      _ = AXUIElementSetAttributeValue(a, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    }
    guard let win = Self.element(a, kAXFocusedWindowAttribute),
      let f = Self.element(a, kAXFocusedUIElementAttribute),
      let role = Self.string(f, kAXRoleAttribute),
      [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole].contains(role),
      Self.string(f, kAXSubroleAttribute) != kAXSecureTextFieldSubrole,
      (Self.read(f, "AXProtectedContent") as? Bool) != true,
      let selection = Self.range(f), selection.length == 0,
      let text = Self.content(f, codex: id == "com.openai.codex", caret: selection.location),
      text.utf16.count <= 32000,
      selection.location <= text.utf16.count
    else { return nil }
    pid = proc
    bundle = id
    app = a
    window = win
    field = f
    windowTitle = Self.string(win, kAXTitleAttribute)
    insertion = Insertion(before: text, caret: selection.location)
  }
  var screenPoint: NSPoint? {
    guard let p = Self.read(field, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID()
    else { return nil }
    var pos = CGPoint.zero
    var size = CGSize.zero
    guard AXValueGetValue(p as! AXValue, .cgPoint, &pos) else { return nil }
    if let v = Self.read(field, kAXSizeAttribute), CFGetTypeID(v) == AXValueGetTypeID() {
      _ = AXValueGetValue(v as! AXValue, .cgSize, &size)
    }
    return NSPoint(
      x: pos.x + size.width / 2,
      y: (NSScreen.screens.first?.frame.maxY ?? 0) - pos.y - size.height / 2)
  }
  func matches() -> Bool {
    guard AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
      NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
      let w = Self.element(app, kAXFocusedWindowAttribute), CFEqual(w, window),
      Self.string(w, kAXTitleAttribute) == windowTitle,
      let f = Self.element(app, kAXFocusedUIElementAttribute), CFEqual(field, f),
      Self.string(f, kAXSubroleAttribute) != kAXSecureTextFieldSubrole,
      (Self.read(f, "AXProtectedContent") as? Bool) != true
    else { return false }
    return true
  }
  func value() -> String? {
    guard matches() else { return nil }
    return Self.content(
      field, codex: bundle == "com.openai.codex", caret: Self.range(field)?.location)
  }
  func send(review: Review) -> Bool {
    guard maySend, WeType.safeModifiers, let v = value(), v.utf16.elementsEqual(review.draft.utf16),
      Self.range(field)?.length == 0,
      review.insertion.before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return false }
    WeType.press(kVK_Return, pid: pid)
    return true
  }
  // AXSet can return before Chromium publishes the updated selection. Do not issue Delete
  // until we have re-read the exact same field, draft and UTF-16 span.
  @MainActor func undo(review: Review, allowed: () -> Bool, log: (String) -> Void) async -> Bool {
    guard allowed(), let v = value(), v.utf16.elementsEqual(review.draft.utf16),
      let span = insertion.insertedRange(after: v), let initial = Self.range(field),
      initial.length == 0
    else {
      log("undo guard")
      return false
    }
    func unchanged() -> Bool {
      guard allowed(), WeType.safeModifiers, let current = value() else { return false }
      return current.utf16.elementsEqual(v.utf16)
    }
    func validate() async -> Bool {
      for ms in [55, 70, 100, 100] {
        try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000)
        guard unchanged() else {
          log("selection target changed")
          return false
        }
        guard let r = Self.range(field) else { continue }
        if r == span {
          guard unchanged() && Self.range(field) == span else { return false }
          log("selection confirmed")
          WeType.press(kVK_Delete, pid: pid)
          return true
        }
        if r != initial {
          log("selection mismatch")
          return false
        }
      }
      return false
    }
    var selection = CFRange(location: span.location, length: span.length)
    if let ax = AXValueCreate(.cfRange, &selection) {
      let result = AXUIElementSetAttributeValue(
        field, kAXSelectedTextRangeAttribute as CFString, ax)
      log("range request \(result.rawValue)")
      if result == .success, await validate() { return true }
    }
    // In a composer that started empty, Cmd-A can only select this one insertion.
    // It never authorizes deletion by itself.
    guard maySend, insertion.before.isEmpty, span.location == 0, span.length == v.utf16.count,
      unchanged(), Self.range(field) == initial
    else {
      log("no safe fallback")
      return false
    }
    log("select inserted draft")
    WeType.press(kVK_ANSI_A, pid: pid, flags: .maskCommand)
    return await validate()
  }
}
