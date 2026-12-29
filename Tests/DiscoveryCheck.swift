import Foundation

@main struct DiscoveryCheck {
  static func main() {
    let ports = MicPort.candidates()
    print("USB audio interfaces with eligible controls", ports.count)
    print("Built-in first generation matched", ports.contains(.first))
    print("Selected microphone available", Receiver.audio != nil)
  }
}
