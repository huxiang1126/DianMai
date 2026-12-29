import AVFoundation
import Speech

@main struct VoiceCheck {
  static func main() async throws {
    print("Installed zh_CN", await LocalCommands.available())
    var errors = 0
    for arg in CommandLine.arguments.dropFirst() {
      let file = try AVAudioFile(
        forReading: URL(fileURLWithPath: arg), commonFormat: .pcmFormatInt16, interleaved: true)
      let (stream, writer) = AsyncStream<AnalyzerInput>.makeStream()
      let task = Task { try await LocalCommands.recognize(stream) }
      var e = Envelope()
      var gate = VoiceGate()
      var ended = false
      let f = file.processingFormat
      precondition(f.sampleRate == 16000 && f.channelCount == 1)
      while file.framePosition < file.length {
        let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 1120)!
        try file.read(into: b)
        let begin = e.bins.count
        e.absorb(b)
        writer.yield(AnalyzerInput(buffer: b))
        if gate.ingest(Array(e.bins.dropFirst(begin))) {
          ended = true
          break
        }
      }
      writer.finish()
      let result = try await task.value.0
      let want: Decision? = arg.contains("undo-") ? .discard : nil
      let ok = (want == result && (want == nil || ended))
      print(arg, "VAD", ended, "result", String(describing: result), ok ? "OK" : "FAIL")
      if !ok { errors += 1 }
    }
    if errors > 0 { exit(1) }
  }
}
