import Foundation

@main struct Checks {
  static func main() {
    var n = 0
    func check(_ test: Bool, _ what: String) {
      if !test {
        print("FAIL", what)
        exit(1)
      }
      n += 1
    }
    for text in ["确认发送", "确认发送。", "确认 发送！", " 确认发送.\n"] {
      check(VoiceRules.command(text) == nil, text)
    }
    for text in ["撤销", " 撤销！", "撤销，", "撤消。", "撤銷", "撤 销……"] {
      check(VoiceRules.command(text) == .discard, text)
    }
    for text in [
      "确认", "发送", "确发送", "撤", "不要撤销", "取消发送", "确认发送吗", "确认发送？", "确认发送，", "可以确认发送吧", "不确认发送",
      "我想说确认发送", "撤销刚才的", "确认发送撤销", "撤销\n确认发送", "",
    ] { check(VoiceRules.command(text) == nil, text) }
    for blank in ["\n", "\r", "\r\n", "\u{200b}"] {
      let empty = Composer.text(blank, codex: true, caret: 0)
      check(empty.isEmpty, "empty paragraph")
      check(Composer.text(blank, codex: false, caret: 0) == blank, "native editor")
      check(Composer.text(blank, codex: true, caret: 1) == blank, "intentional line")
      check(Composer.text("文" + blank, codex: true, caret: 0) == "文" + blank, "preserve draft")
      check(
        Insertion(before: empty, caret: 0).insertedRange(after: "点麦测试。")
          == NSRange(location: 0, length: 5), "Codex insertion")
    }
    var filter = PressFilter()
    check(!filter.edge(flags: 0, now: 0), "up only")
    check(!filter.edge(flags: 2, now: 0.04), "wrong usage")
    check(filter.edge(flags: 1, now: 1), "down")
    check(!filter.edge(flags: 1, now: 1.8), "held")
    check(!filter.edge(flags: 0, now: 2.0), "release")
    check(filter.edge(flags: 1, now: 2.1), "second")
    _ = filter.edge(flags: 0, now: 2.15)
    check(!filter.edge(flags: 1, now: 2.25), "chatter")
    var hardware = PressFilter()
    var presses = 0
    let log = try! String(contentsOfFile: "Tests/Fixtures/receiver.txt", encoding: .utf8)
    for line in log.split(separator: "\n").dropFirst() {
      let parts = line.split(separator: " ")
      if hardware.edge(flags: UInt8(parts[2].suffix(2), radix: 16)!, now: Double(parts[0])!) {
        presses += 1
      }
    }
    let expected = log.components(separatedBy: "flags=01").count - 1
    check(presses == expected, "hid replay")
    print("Replayed \(presses) real receiver presses")
    let a = Insertion(before: " A🪷和书", caret: 4)
    check(a.insertedRange(after: " A🪷河流和书") == NSRange(location: 4, length: 2), "UTF-16")
    check(a.insertedRange(after: " A🪷 和书") == nil, "space")
    check(a.insertedRange(after: " A🪷河流和花") == nil, "changed old text")
    check(a.insertedRange(after: " A🪷和书甲") == nil, "changed cursor")
    let r = Review(insertion: Insertion(before: "", caret: 0), draft: "把这句话写短。", time: 100)
    for time in [99.0, 100.0, 109.999, 110.0, 144.0, 145.0] {
      for voice in [true, false] {
        for same in [true, false] {
          for field in [true, false] {
            for current in [r.draft, "改了一句"] {
              for action: Decision in [.send, .discard] {
                let ok =
                  time >= 100 && time < (voice ? 110 : 145) && same && current == r.draft
                  && (action == .discard || (!voice && field))
                check(
                  r.permits(
                    action, at: time, voice: voice, observed: current, sameTarget: same,
                    sendable: field) == ok, "review matrix")
              }
            }
          }
        }
      }
    }
    let existing = Review(insertion: a, draft: " A🪷河流和书", time: 5)
    check(
      !existing.permits(
        .send, at: 6, voice: false, observed: existing.draft, sameTarget: true, sendable: true),
      "previous draft must not send")
    check(
      existing.permits(
        .discard, at: 6, voice: true, observed: existing.draft, sameTarget: true, sendable: true),
      "previous draft undo")
    for interval in [
      0.06, 0.15, 0.17, 0.20, 0.225, 0.26, 0.33, 0.55, 0.912, 1.007, 1.808, 1.888, 2.19, 2.21, 2.84,
      3.19, 3.21, 5,
    ] {
      var gate = ReviewGate()
      check(gate.tap(at: 1) == .first, "first tap")
      let pair = interval >= 0.18 && interval < 3.2
      check(
        gate.tap(at: 1 + interval) == (pair ? .countdown : (interval < 0.18 ? .waiting : .first)),
        "gate")
      check(
        gate.advance(at: 1 + interval + 1.6, voiceInFlight: false) == .waiting, "no early return")
      check(
        gate.advance(at: 1 + interval + (pair ? 2.3 : 3.25), voiceInFlight: false)
          == (pair ? .send : .retain),
        "late decision")
      check(gate.advance(at: 1 + interval + 3.5, voiceInFlight: false) == .waiting, "once")
    }
    for d in [0.28, 0.53, 0.912, 1.007, 1.888, 2.17] {
      for e in [0.28, 0.5, 0.912, 1.007, 1.808, 2.17] {
        var g = ReviewGate()
        check(
          g.tap(at: 10) == .first && g.tap(at: 10 + d) == .countdown
            && g.tap(at: 10 + d + e) == .undo, "triple")
        check(
          !g.pending && g.advance(at: 10 + d + e + 2.5, voiceInFlight: false) == .waiting,
          "no delayed send after undo")
      }
    }
    var pair = ReviewGate()
    _ = pair.tap(at: 1)
    _ = pair.tap(at: 2)
    check(
      pair.advance(at: 4.3, voiceInFlight: true) == .listen, "oral undo began just before deadline")
    check(pair.advance(at: 6.8, voiceInFlight: true) == .retain, "ambiguous audio retains")
    _ = pair.tap(at: 10)
    _ = pair.tap(at: 11)
    pair.uncertain()
    check(pair.advance(at: 13.3, voiceInFlight: false) == .retain, "unrelated utterance")
    _ = pair.tap(at: 20)
    _ = pair.tap(at: 21)
    check(pair.advance(at: 32, voiceInFlight: false) == .retain, "stale timer")
    check(
      r.permits(
        .discard, at: 120, voice: true, observed: r.draft, sameTarget: true, sendable: true,
        voiceDeadline: 121), "reopened voice")
    check(
      !r.permits(
        .send, at: 120, voice: true, observed: r.draft, sameTarget: true, sendable: true,
        voiceDeadline: 121), "no voice send")
    var tapNoise = VoiceGate()
    for _ in 0..<4 {
      _ = tapNoise.ingest(Array(repeating: 0.52, count: 4))
      _ = tapNoise.ingest(Array(repeating: 0.0003, count: 88))
      check(!tapNoise.speech, "do not accumulate isolated transients")
    }
    var speech = VoiceGate()
    check(!speech.ingest(Array(repeating: 0.09, count: 9)) && speech.speech, "pause on speech")
    check(!speech.ingest(Array(repeating: 0.0002, count: 55)), "no early finish")
    check(speech.ingest([0.0002]), "complete phrase")
    check(!SettleWindow.expired(elapsed: 8.2, quiet: 0.03), "rewrite still in progress")
    check(SettleWindow.expired(elapsed: 8.2, quiet: 8.1), "no rewrite")
    check(SettleWindow.expired(elapsed: 20.1, quiet: 0.05), "rewrite hard limit")
    for d in [1.6, 2.2, 3.0] {
      var checkGate = ReviewGate(duration: d)
      _ = checkGate.tap(at: 1)
      check(checkGate.advance(at: 4.1, voiceInFlight: false) == .waiting, "pair window independent")
      check(checkGate.tap(at: 4.15) == .countdown, "slow second tap")
      check(
        checkGate.advance(at: 4.15 + d - 0.1, voiceInFlight: false) == .waiting,
        "full review interval")
      check(
        checkGate.advance(at: 4.15 + d + 0.1, voiceInFlight: false) == .send,
        "send at chosen duration")
      _ = checkGate.tap(at: 11)
      check(checkGate.advance(at: 14.23, voiceInFlight: false) == .retain, "single press expires")
      _ = checkGate.tap(at: 16)
      check(
        checkGate.tap(at: 16.21) == .countdown && checkGate.tap(at: 16.42) == .undo,
        "three real edges")
    }
    var fast = PressFilter()
    _ = fast.edge(flags: 1, now: 1)
    _ = fast.edge(flags: 0, now: 1.208)
    check(fast.edge(flags: 1, now: 1.224), "immediate tap after a 208 ms pulse")
    check(MicBinding.first.valid, "first microphone profile")
    check(MicPort.ids("Internal Microphone") == nil, "no internal audio")
    check(MicPort.ids("USB:123:4567") == nil, "short identifiers")
    check(MicPort.ids("USB:1234:ffff")?.1 == 65535, "case-insensitive")
    for page in [1, 7, 8, 11, 12, 13, 0xff00, 0xffff, 0x10000] {
      let port = MicPort(
        model: "External:1234:abcd", vendor: 0x1234, product: 0xabcd, page: page, usage: 1)
      check(port.allowed == [11, 12, 0xff00, 0xffff].contains(page), "exclude unrelated HID")
    }
    check(
      !MicPort(model: "USB:1234:0001", vendor: 1, product: 1, page: 12, usage: 1).allowed,
      "unmatched device")
    check(MicSignal.parse(id: 2, bytes: [2, 1]) == MicBinding.first.signal, "prefixed DJI")
    check(MicSignal.parse(id: 2, bytes: [1]) == MicBinding.first.signal, "unprefixed DJI")
    check(MicSignal.parse(id: 2, bytes: [2, 0])?.released == true, "released DJI")
    check(MicSignal.parse(id: 0, bytes: [0, 1, 1, 1]) == nil, "no changing status payload")
    check(MicSignal.parse(id: 0, bytes: Array(repeating: 0, count: 65)) == nil, "large reports")
    check(MicSignal.parse(id: 0, bytes: []) == nil, "empty report")
    check(MicSignal.parse(id: 258, bytes: [1]) == nil, "invalid report ID")
    for id: UInt32 in [0, 2, 8, 255] {
      let down = MicSignal(id: id, payload: [8, 0, 0])
      let up = MicSignal(id: id, payload: [0, 0, 0])
      let other = MicSignal(id: id, payload: [0, 4, 0])
      let irrelevant = MicSignal(id: id == 0 ? 1 : 0, payload: [0, 0, 0])
      check(down.code(for: down) == 1 && down.code(for: up) == 0, "exact pair")
      check(
        down.code(for: other) == nil && down.code(for: irrelevant) == nil,
        "unrelated key or interface")
      var training = MicLesson()
      training.accept(up, at: 0)
      for t: Double in [1, 2, 3] {
        training.accept(down, at: t)
        training.accept(down, at: t + 0.01)
        training.accept(irrelevant, at: t + 0.02)
        check(training.ready == nil, "no activation until third release")
        training.accept(up, at: t + 0.24)
        check(training.presses == Int(t), "one complete press and release")
      }
      check(training.ready == down, "three consistent short presses")
      training.accept(down, at: 4.5)
      check(training.failed && training.ready == nil, "background train rejected")
      for gap in [0.001, 1.3] {
        var blocked = MicLesson()
        blocked.accept(down, at: 0)
        blocked.accept(up, at: gap)
        check(blocked.failed, "spike or held")
      }
      var mixed = MicLesson()
      mixed.accept(down, at: 0)
      mixed.accept(up, at: 0.3)
      mixed.accept(other, at: 1)
      check(mixed.failed, "different key")
    }
    let duplicate = try! JSONDecoder().decode(
      MicBinding.self, from: JSONEncoder().encode(MicBinding.first))
    check(duplicate == .first, "persistent binding")
    print("PASS \(n) checks")
  }
}
