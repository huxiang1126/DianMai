import Foundation

enum Decision: Equatable { case send, discard }

enum VoiceRules {
  // Only one complete utterance. A sentence *mentioning* the command is never a command.
  static func command(_ text: String) -> Decision? {
    var value = text.trimmingCharacters(in: .whitespacesAndNewlines)
    while let last = value.last, "。.!！,，、…".contains(last) { value.removeLast() }
    value = value.filter { !$0.isWhitespace }
    switch value {
    case "撤销", "撤消", "撤銷": return .discard
    default: return nil
    }
  }
}

struct PressFilter {
  // These transmitters hold their report high for 208–240 ms. A new edge needs
  // a release, and an additional floor rejects chatter without eating a fresh report.
  static let debounce: TimeInterval = 0.18
  private var down = false
  private var last: TimeInterval = -100
  mutating func edge(flags: UInt8, now: TimeInterval) -> Bool {
    if flags == 0 {
      down = false
      return false
    }
    // Only volume-up was observed on this first-generation pair.
    guard flags == 1, !down else { return false }
    down = true
    guard now - last >= Self.debounce else { return false }
    last = now
    return true
  }
}

enum Composer {
  // Chromium can expose an empty paragraph as a single line break.
  // Only normalize an entire empty paragraph at position zero, never trim a real draft.
  static func text(_ raw: String, codex: Bool, caret: Int?) -> String {
    if codex && caret == 0 && ["\n", "\r", "\r\n", "\u{200b}"].contains(raw) { return "" }
    return raw
  }
}

struct Insertion {
  let before: String
  let caret: Int
  func insertedRange(after: String) -> NSRange? {
    let old = before as NSString
    let new = after as NSString
    guard caret >= 0, caret <= old.length, new.length > old.length else { return nil }
    let n = new.length - old.length
    let inserted = NSRange(location: caret, length: n)
    guard new.replacingCharacters(in: inserted, with: "").utf16.elementsEqual(before.utf16),
      !new.substring(with: inserted).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return nil }
    return inserted
  }
}

struct Review {
  let insertion: Insertion
  let draft: String
  let time: TimeInterval
  static let listenLimit: TimeInterval = 10
  static let buttonLimit: TimeInterval = 45
  func permits(
    _ action: Decision, at now: TimeInterval, voice: Bool, observed: String,
    sameTarget: Bool, sendable: Bool, voiceDeadline: TimeInterval? = nil
  ) -> Bool {
    guard sameTarget, observed.utf16.elementsEqual(draft.utf16), now >= time,
      now - time < Self.buttonLimit, !voice || now < (voiceDeadline ?? time + Self.listenLimit),
      insertion.insertedRange(after: draft) != nil
    else { return false }
    // Never send preexisting text on the user's behalf.
    return action == .discard
      || (!voice && sendable
        && insertion.before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
  }
}

/// The stop press never reaches this counter. A second press only arms the timer.
/// The third press cancels the timer before asking the editor to undo.
struct ReviewGate {
  enum Reply: Equatable { case waiting, first, countdown, undo, send, retain, listen }
  static let window: TimeInterval = 2.2
  static let durations: [TimeInterval] = [1.6, window, 3]
  static let pairWindow: TimeInterval = 3.2
  let duration: Double
  init(duration: Double = ReviewGate.window) {
    self.duration = Self.durations.contains(duration) ? duration : Self.window
  }
  private(set) var taps = 0
  private(set) var last: TimeInterval = 0
  private(set) var unclearVoice = false
  var pending: Bool { taps > 0 }
  var sending: Bool { taps == 2 }
  mutating func uncertain() { if sending { unclearVoice = true } }
  mutating func tap(at now: TimeInterval) -> Reply {
    if taps > 0 && now - last < PressFilter.debounce { return .waiting }
    if taps == 1 && now - last >= Self.pairWindow { taps = 0 }
    if taps == 2 {
      self = ReviewGate(duration: duration)
      return .undo
    }
    last = now
    taps += 1
    return sending ? .countdown : .first
  }
  mutating func advance(at now: TimeInterval, voiceInFlight: Bool) -> Reply {
    guard pending, now - last >= (sending ? duration : Self.pairWindow) else { return .waiting }
    if sending && voiceInFlight && now - last < 4.6 { return .listen }
    let send = sending && !voiceInFlight && !unclearVoice && now - last < 4.6
    self = ReviewGate(duration: duration)
    return send ? .send : .retain
  }
}

// Non-overlapping 10 ms measurements. A peak held for the visual meter must never
// be counted a second time by the voice activity detector.
struct VoiceGate {
  private var recent: UInt32 = 0
  private var quiet = 0
  private var floor: Float = 0.0015
  private(set) var speech = false
  mutating func ingest(_ frames: [Float]) -> Bool {
    for peak in frames {
      let active = peak > max(0.005, floor * 3.2)
      if !speech && !active { floor = min(0.006, max(0.0006, 0.96 * floor + 0.04 * peak)) }
      recent = ((recent << 1) | (active ? 1 : 0)) & 0x3ffff
      if recent.nonzeroBitCount >= 9 { speech = true }
      quiet = active ? 0 : quiet + 1
    }
    return speech && quiet >= 56
  }
}

enum SettleWindow {
  static func expired(elapsed: Double, quiet: Double) -> Bool {
    elapsed > 20 || (elapsed > 8 && quiet > 3.5)
  }
}
