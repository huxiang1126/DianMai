import AVFoundation
import Foundation
import Speech

enum MicError: LocalizedError {
  case disconnected, configuration, format, missingModel, noFrames, interrupted
  var errorDescription: String? {
    switch self {
    case .disconnected: return "请用数据线连接所选接收器"
    case .configuration: return "无法打开选定的麦克风，请检查麦克风权限"
    case .format: return "接收器音频格式异常，请拔插后重试"
    case .missingModel: return "这台 Mac 缺少简体中文语音模型"
    case .noFrames: return "没有音频数据，请检查接收器连接"
    case .interrupted: return "听写已中断，请重新按一下"
    }
  }
}
enum Receiver {
  static var devices: [AVCaptureDevice] {
    AVCaptureDevice.DiscoverySession(
      deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
    ).devices.filter { $0.isConnected }
  }
  static func audio(for port: MicPort) -> AVCaptureDevice? {
    let inputs = devices.filter {
      $0.modelID.caseInsensitiveCompare(port.model) == .orderedSame
        && (port != .first || $0.manufacturer.contains("DJI"))
    }
    return inputs.count == 1 ? inputs.first : nil
  }
  static var audio: AVCaptureDevice? { audio(for: MicBinding.current.port) }
}
struct Envelope {
  // Peak level per 10 ms, held only during this utterance. No recordings on disk.
  var bins = [Float]()
  var count = 0, peak: Float = 0, total = 0
  mutating func absorb(_ buffer: AVAudioPCMBuffer) {
    guard let p = buffer.int16ChannelData?[0] else { return }
    for i in 0..<Int(buffer.frameLength) {
      peak = max(peak, abs(Float(p[i])) / 32768)
      count += 1
      if count == 160 {
        bins.append(peak)
        peak = 0
        count = 0
      }
    }
    total += Int(buffer.frameLength)
  }
  var recentPeak: Float { bins.suffix(10).max() ?? 0 }
  var seconds: Double { Double(total) / 16000 }
}
final class ReceiverAudio: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate,
  @unchecked Sendable
{
  private let work = DispatchQueue(label: "si.huxiang.micgo.session", qos: .userInitiated)
  private let samples = DispatchQueue(label: "si.huxiang.micgo.samples", qos: .userInitiated)
  private let session = AVCaptureSession()
  private let output = AVCaptureAudioDataOutput()
  private var envelope = Envelope()
  private var lastTick = 0
  private var failed = false
  private var input: AVCaptureDeviceInput?
  private var feed: ((AVAudioPCMBuffer) -> Void)?
  private var update: ((Float, [Float]) -> Void)?
  private var failure: ((Error) -> Void)?
  private let allowLogging: Bool
  init(diagnostics: Bool = false) { allowLogging = diagnostics }

  // Configuration is independent from the system's default input and output.
  func start(
    onFrame: @escaping (AVAudioPCMBuffer) -> Void, meter: @escaping (Float, [Float]) -> Void,
    failure: @escaping (Error) -> Void, ready: @escaping () -> Void
  ) {
    work.async { [self] in
      samples.sync {
        envelope = Envelope()
        lastTick = 0
        failed = false
        self.feed = onFrame
        self.update = meter
        self.failure = failure
      }
      do {
        guard let dev = Receiver.audio else { throw MicError.disconnected }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
          throw MicError.configuration
        }
        if input?.device.uniqueID != dev.uniqueID || input?.device.isConnected != true {
          session.beginConfiguration()
          do {
            defer { session.commitConfiguration() }
            for i in session.inputs { session.removeInput(i) }
            for o in session.outputs { session.removeOutput(o) }
            input = nil
            let src = try AVCaptureDeviceInput(device: dev)
            guard session.canAddInput(src) else { throw MicError.configuration }
            session.addInput(src)
            output.audioSettings = [
              AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
              AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
              AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsFloatKey: false,
              AVLinearPCMIsNonInterleaved: false,
            ]
            guard session.canAddOutput(output) else { throw MicError.configuration }
            session.addOutput(output)
            output.setSampleBufferDelegate(self, queue: samples)
            input = src
          }
        }
        session.startRunning()
        guard session.isRunning, dev.isConnected else { throw MicError.configuration }
        ready()
      } catch { failure(error) }
    }
  }
  func stop(_ done: @escaping (Envelope) -> Void) {
    work.async { [self] in
      if session.isRunning { session.stopRunning() }
      samples.async { [self] in
        feed = nil
        update = nil
        failure = nil
        let saved = envelope
        envelope = Envelope()
        done(saved)
      }
    }
  }
  func captureOutput(
    _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard feed != nil, !failed else { return }
    guard let desc = CMSampleBufferGetFormatDescription(sampleBuffer),
      let fmt = AVAudioFormat(cmAudioFormatDescription: desc) as AVAudioFormat?,
      fmt.sampleRate == 16000, fmt.channelCount == 1, fmt.commonFormat == .pcmFormatInt16,
      let b = AVAudioPCMBuffer(
        pcmFormat: fmt, frameCapacity: AVAudioFrameCount(sampleBuffer.numSamples))
    else {
      failed = true
      failure?(MicError.format)
      return
    }
    b.frameLength = b.frameCapacity
    guard
      CMSampleBufferCopyPCMDataIntoAudioBufferList(
        sampleBuffer, at: 0, frameCount: Int32(b.frameLength), into: b.mutableAudioBufferList)
        == noErr
    else {
      failed = true
      failure?(MicError.format)
      return
    }
    if allowLogging && envelope.total == 0 { print("output", fmt) }
    envelope.absorb(b)
    if envelope.total - lastTick >= 1050 {
      let fresh = Array(envelope.bins.dropFirst(lastTick / 160))
      lastTick = envelope.bins.count * 160
      update?(envelope.recentPeak, fresh)
    }
    feed?(b)
  }
}
