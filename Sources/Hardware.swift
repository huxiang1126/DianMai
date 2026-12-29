import AVFoundation
import AppKit
import Carbon.HIToolbox
import CoreAudio
import IOKit.hid

extension MicPort {
  var match: [String: Any] {
    [
      "VendorID": vendor, "ProductID": product, "PrimaryUsagePage": page, "PrimaryUsage": usage,
      "Transport": "USB",
    ]
  }
  // Inspect descriptors only. No input, microphone capture or HID seize during enumeration.
  static func candidates() -> [Self] {
    let inputs = Receiver.devices
    let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
    let matches = inputs.compactMap { dev -> [String: Any]? in
      guard let (v, p) = ids(dev.modelID) else { return nil }
      return ["Transport": "USB", "VendorID": v, "ProductID": p]
    }
    guard !matches.isEmpty else { return [] }
    IOHIDManagerSetDeviceMatchingMultiple(manager, matches as CFArray)
    guard let devices = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return [] }
    let ports = devices.compactMap { dev -> Self? in
      func prop(_ key: String) -> Int {
        (IOHIDDeviceGetProperty(dev, key as CFString) as? NSNumber)?.intValue ?? -1
      }
      let v = prop("VendorID")
      let p = prop("ProductID")
      let same = inputs.filter { mic in
        guard let (mv, mp) = ids(mic.modelID) else { return false }
        return mv == v && mp == p
      }
      guard same.count == 1, (1...65).contains(prop("MaxInputReportSize")) else { return nil }
      let port = Self(
        model: same[0].modelID, vendor: v, product: p, page: prop("PrimaryUsagePage"),
        usage: prop("PrimaryUsage"))
      guard port.allowed, safeCollection(dev) else { return nil }
      return port
    }
    return ports.filter { port in ports.filter { $0 == port }.count == 1 }.sorted {
      $0.label < $1.label
    }
  }
  static func safeCollection(_ dev: IOHIDDevice) -> Bool {
    guard let members = IOHIDDeviceCopyMatchingElements(dev, nil, 0) as? [IOHIDElement],
      !members.isEmpty
    else { return false }
    return !members.contains { el in
      let pg = IOHIDElementGetUsagePage(el)
      return pg == 7 || (pg == 1 && [1, 2, 6, 7].contains(IOHIDElementGetUsage(el)))
    }
  }
}

final class Remote {
  private var binding = MicBinding.first
  private var listeningForKey: ((MicSignal) -> Void)?
  private var qualified = Set<UInt>()
  var onPress: (() -> Void)?
  var onConnection: ((Int) -> Void)?
  private var manager: IOHIDManager?
  private var filter = PressFilter()
  private var attached = Set<UInt>()
  private(set) var error: IOReturn = 0
  var count: Int { attached.count }
  private func change(_ device: IOHIDDevice, present: Bool) {
    let key = UInt(bitPattern: Unmanaged.passUnretained(device).toOpaque())
    if present {
      attached.insert(key)
      if binding.port == .first || MicPort.safeCollection(device) { qualified.insert(key) }
    } else {
      attached.remove(key)
      qualified.remove(key)
    }
    filter = PressFilter()
    onConnection?(count == 1 && qualified.isEmpty ? 0 : count)
  }
  func start(_ selected: MicBinding = .current, learning: ((MicSignal) -> Void)? = nil) {
    stop()
    guard selected.valid else {
      error = kIOReturnBadArgument
      return
    }
    binding = selected
    listeningForKey = learning
    let m = IOHIDManagerCreate(kCFAllocatorDefault, 0)
    manager = m
    IOHIDManagerSetDeviceMatching(m, selected.port.match as CFDictionary)
    let ptr = Unmanaged.passUnretained(self).toOpaque()
    IOHIDManagerRegisterDeviceMatchingCallback(
      m,
      { p, code, _, dev in
        guard code == kIOReturnSuccess, let p else { return }
        Unmanaged<Remote>.fromOpaque(p).takeUnretainedValue().change(dev, present: true)
      }, ptr)
    IOHIDManagerRegisterDeviceRemovalCallback(
      m,
      { p, _, _, dev in
        if let p {
          Unmanaged<Remote>.fromOpaque(p).takeUnretainedValue().change(dev, present: false)
        }
      }, ptr)
    IOHIDManagerRegisterInputReportCallback(
      m,
      { ptr, code, sender, type, id, report, n in
        guard let ptr, code == kIOReturnSuccess, type == kIOHIDReportTypeInput,
          n > 0, n <= 65, let sender
        else { return }
        let me = Unmanaged<Remote>.fromOpaque(ptr).takeUnretainedValue()
        guard me.error == 0, me.count == 1, me.qualified.contains(UInt(bitPattern: sender)) else {
          return
        }
        if me.binding == .first && me.listeningForKey == nil {
          guard id == 2, n == 1 || (n == 2 && report[0] == 2) else { return }
        }
        guard
          let signal = MicSignal.parse(
            id: id, bytes: Array(UnsafeBufferPointer(start: report, count: n)))
        else { return }
        if let learn = me.listeningForKey {
          learn(signal)
          return
        }
        guard let flags = me.binding.signal.code(for: signal) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if me.filter.edge(flags: flags, now: now) { me.onPress?() }
      }, ptr)
    IOHIDManagerScheduleWithRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    error = IOHIDManagerOpen(m, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
    if error != 0 { stop() }
  }
  func stop() {
    if let m = manager {
      IOHIDManagerUnscheduleFromRunLoop(m, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
      IOHIDManagerClose(m, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
    }
    manager = nil
    listeningForKey = nil
    qualified.removeAll()
    attached.removeAll()
    filter = PressFilter()
  }
  deinit { stop() }
}

enum WeType {
  static let bundle = "com.tencent.inputmethod.wetype"
  static var process: pid_t? {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first?.processIdentifier
  }
  private static func values(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector)
    -> [UInt32]
  {
    var addr = AudioObjectPropertyAddress(
      mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &addr, 0, nil, &size) == noErr,
      size > 0, size < 1_000_000, size % 4 == 0
    else { return [] }
    var values = [UInt32](repeating: 0, count: Int(size / 4))
    guard AudioObjectGetPropertyData(object, &addr, 0, nil, &size, &values) == noErr else {
      return []
    }
    return Array(values.prefix(Int(size / 4)))
  }
  static func recording(_ pid: pid_t) -> Bool {
    let list = values(
      AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList)
    return list.contains {
      values($0, kAudioProcessPropertyPID).first == UInt32(pid)
        && values($0, kAudioProcessPropertyIsRunningInput).first == 1
    }
  }
  private static let source = CGEventSource(stateID: .privateState)
  static func functionKey(_ down: Bool) {
    guard
      let ev = CGEvent(
        keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Function), keyDown: down)
    else { return }
    ev.type = .flagsChanged
    ev.flags = down ? [.maskSecondaryFn] : []
    ev.post(tap: .cghidEventTap)
  }
  static func press(_ key: Int, pid: pid_t? = nil, flags: CGEventFlags = []) {
    for down in [true, false] {
      guard let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(key), keyDown: down)
      else { continue }
      e.flags = flags
      if let pid { e.postToPid(pid) } else { e.post(tap: .cghidEventTap) }
    }
  }
  static var safeModifiers: Bool {
    CGEventSource.flagsState(.combinedSessionState).intersection([
      .maskAlternate, .maskCommand, .maskControl, .maskShift, .maskSecondaryFn,
    ]).isEmpty
  }
}
