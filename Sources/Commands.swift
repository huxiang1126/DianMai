import AVFoundation
import Foundation
import Speech

enum LocalCommands {
  static func available() async -> Bool {
    guard SpeechTranscriber.isAvailable else { return false }
    return await SpeechTranscriber.installedLocales.contains {
      $0.identifier.replacingOccurrences(of: "-", with: "_") == "zh_CN"
    }
  }
  static func recognize(_ input: AsyncStream<AnalyzerInput>) async throws -> (Decision?, Bool) {
    let transcriber = SpeechTranscriber(locale: Locale(identifier: "zh_CN"), preset: .transcription)
    let engine = SpeechAnalyzer(modules: [transcriber])
    let context = AnalysisContext()
    context.contextualStrings[.general] = ["撤销"]
    try? await engine.setContext(context)
    let read = Task<String, Error> {
      var text = ""
      for try await r in transcriber.results where r.isFinal {
        text += String(r.text.characters)
      }
      return text
    }
    do {
      if let end = try await engine.analyzeSequence(input) {
        try await engine.finalizeAndFinish(through: end)
      } else {
        await engine.cancelAndFinishNow()
      }
      let result = try await read.value
      try Task.checkCancellation()
      return (
        VoiceRules.command(result), !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      )
    } catch {
      await engine.cancelAndFinishNow()
      read.cancel()
      throw error
    }
  }
}

// UI state is confined to the main queue. The audio queue only yields immutable buffers.
final class CommandWindow {
  private let mic = ReceiverAudio()
  private var gate = VoiceGate()
  private var continuation: AsyncStream<AnalyzerInput>.Continuation?
  private var recognizer: Task<Void, Never>?
  private var token = UUID()
  private var collecting = false
  var inFlight: Bool { gate.speech && recognizer != nil }
  var ready: (() -> Void)?
  var finished: ((Decision?, Bool) -> Void)?
  var failed: (() -> Void)?
  var level: ((Float) -> Void)?

  func start() {
    stop()
    let this = token
    gate = VoiceGate()
    let (stream, writer) = AsyncStream<AnalyzerInput>.makeStream()
    continuation = writer
    collecting = true
    recognizer = Task { @MainActor [weak self] in
      do {
        let decision = try await LocalCommands.recognize(stream)
        guard let self, self.token == this, !self.collecting, !Task.isCancelled else { return }
        self.finished?(decision.0, decision.1)
      } catch {
        guard let self, self.token == this, !Task.isCancelled else { return }
        self.stop()
        self.failed?()
      }
    }
    mic.start(
      onFrame: { buffer in writer.yield(AnalyzerInput(buffer: buffer)) },
      meter: { [weak self] peak, frames in
        DispatchQueue.main.async { [weak self] in
          guard let self, self.token == this, self.collecting else { return }
          let ended = self.gate.ingest(frames)
          self.level?(peak)
          if ended {
            self.collecting = false
            self.mic.stop { _ in writer.finish() }
          }
        }
      },
      failure: { [weak self] _ in
        DispatchQueue.main.async { [weak self] in
          guard let self, self.token == this else { return }
          self.stop()
          self.failed?()
        }
      },
      ready: { [weak self] in
        DispatchQueue.main.async { [weak self] in
          guard let self, self.token == this else { return }
          self.ready?()
        }
      })
  }
  // Stop audio at the deadline. A phrase already spoken may finish decoding.
  func finishPhrase() {
    guard collecting else { return }
    collecting = false
    let writer = continuation
    mic.stop { _ in writer?.finish() }
  }
  func stop() {
    token = UUID()
    if collecting { mic.stop { _ in } }
    collecting = false
    continuation?.finish()
    continuation = nil
    recognizer?.cancel()
    recognizer = nil
  }
}
