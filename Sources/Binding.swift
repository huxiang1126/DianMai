import Foundation

// A USB audio model and a single, non-keyboard HID collection on the same VID/PID.
// Never use a product name alone, a default microphone, a serial or an OS key hook.
struct MicPort: Codable, Equatable, Hashable {
  let model: String
  let vendor, product, page, usage: Int
  static let first = MicPort(
    model: "Wireless Microphone RX:2CA3:4008", vendor: 0x2ca3, product: 0x4008, page: 12, usage: 1)

  static func ids(_ model: String) -> (Int, Int)? {
    let parts = model.split(separator: ":")
    guard parts.count >= 3, parts.last!.count == 4, parts[parts.count - 2].count == 4,
      let vendor = Int(parts[parts.count - 2], radix: 16),
      let product = Int(parts.last!, radix: 16),
      (1...65535).contains(vendor), (1...65535).contains(product)
    else { return nil }
    return (vendor, product)
  }
  var allowed: Bool {
    guard let (v, p) = Self.ids(model), v == vendor, p == product, (0...65535).contains(usage)
    else { return false }
    return page == 12 || page == 11 || (0xff00...0xffff).contains(page)
  }
  var label: String {
    let name = String(model.dropLast(10)).prefix(36)
    return String(name) + String(format: "  ·  %04X/%02X", page, usage)
  }
}
struct MicSignal: Codable, Equatable {
  let id: UInt32
  let payload: [UInt8]
  var valid: Bool {
    id <= 255 && (1...64).contains(payload.count) && payload.filter { $0 != 0 }.count <= 2
  }
  var released: Bool { payload.allSatisfy { $0 == 0 } }
  func code(for other: Self) -> UInt8? {
    guard other.id == id, payload.count == other.payload.count else { return nil }
    if other.released { return 0 }
    return other == self ? 1 : nil
  }
  static func parse(id: UInt32, bytes: [UInt8]) -> Self? {
    guard id <= 255, !bytes.isEmpty, bytes.count <= 65 else { return nil }
    let hasID = id != 0 && bytes.count > 1 && bytes.first == UInt8(id)
    let candidate = Self(id: id, payload: hasID ? Array(bytes.dropFirst()) : bytes)
    return candidate.valid ? candidate : nil
  }
}
struct MicBinding: Codable, Equatable {
  let port: MicPort
  let signal: MicSignal
  static let first = MicBinding(port: .first, signal: .init(id: 2, payload: [1]))
  var valid: Bool { port.allowed && signal.valid && !signal.released }
  private static let key = "selectedMicBinding"
  static var current: Self {
    guard let data = UserDefaults.standard.data(forKey: key),
      let active = try? JSONDecoder().decode(Self.self, from: data), active.valid
    else { return .first }
    return active
  }
  func save() {
    guard valid else { return }
    if self == .first {
      UserDefaults.standard.removeObject(forKey: Self.key)
    } else if let data = try? JSONEncoder().encode(self) {
      UserDefaults.standard.set(data, forKey: Self.key)
    }
  }
}

// A noisy or changing status report must not silently become a remote.
// Learn only identical, short, released presses and require explicit activation.
struct MicLesson {
  private(set) var presses = 0
  private(set) var failed = false
  private var expected: MicSignal?
  private var began: Double?
  private var releasedAt: Double?
  var ready: MicSignal? { !failed && presses == 3 && began == nil ? expected : nil }
  mutating func accept(_ packet: MicSignal, at time: TimeInterval) {
    guard !failed, packet.valid else { return }
    if let expected, packet.id != expected.id { return }
    if packet.released {
      guard let down = began else { return }
      guard expected?.code(for: packet) == 0, time - down >= 0.018, time - down < 1.25 else {
        failed = true
        return
      }
      presses += 1
      began = nil
      releasedAt = time
    } else {
      guard presses < 3, expected == nil || expected == packet else {
        failed = true
        return
      }
      if began != nil { return }
      if let last = releasedAt, time - last < 0.12 {
        failed = true
        return
      }
      expected = packet
      began = time
    }
  }
}
