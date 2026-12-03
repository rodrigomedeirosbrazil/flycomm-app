import AVFoundation
import AudioToolbox
import Flutter

/// AAC-LC encoder behind the `flycomm/aac` method channel.
///
/// One session is one speech burst: `start` opens an `AVAudioConverter`,
/// `encode` feeds it 16-bit little-endian mono PCM, and `finish` flushes what
/// the converter still holds and releases it. Every call returns the raw AAC
/// access units produced so far, without ADTS (the Dart side adds the header
/// and cuts the segments). A call may return an empty list: the encoder has
/// latency, and PCM is only converted in whole 1024-sample frames.
///
/// This class never touches `AVAudioSession`. The session has a single owner on
/// the Dart side (`radioSessionConfiguration`), and the converter does not need
/// it.
final class AacEncoderChannel: NSObject {
  static let channelName = "flycomm/aac"

  private static let framesPerPacket: AVAudioFrameCount = 1024
  private static let bytesPerSample = 2
  // Packets requested per `convert` call; the loop in `convert` asks again when
  // the buffer comes back full.
  private static let packetsPerCall: AVAudioPacketCount = 8
  // Guards against a converter that keeps answering `haveData` forever.
  private static let maxConvertCalls = 10_000

  private struct Session {
    let converter: AVAudioConverter
    let inputFormat: AVAudioFormat
    let outputFormat: AVAudioFormat
  }

  private let channel: FlutterMethodChannel
  private let queue = DispatchQueue(label: "flycomm.aac")

  // Touched only on `queue`.
  private var session: Session?
  private var pending = Data()

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: AacEncoderChannel.channelName, binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
  }

  func dispose() {
    channel.setMethodCallHandler(nil)
    queue.async { [self] in
      session = nil
      pending = Data()
    }
  }

  /// Runs a block on the converter queue and waits. The tests drive the
  /// encoder through this instead of the method channel.
  func onQueue<T>(_ block: () throws -> T) rethrows -> T {
    try queue.sync(execute: block)
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    // Read the arguments here, run the converter on our queue.
    switch call.method {
    case "start":
      guard let args = call.arguments as? [String: Any],
        let bitRate = args["bitRate"] as? Int,
        let sampleRate = args["sampleRate"] as? Int
      else {
        result(FlutterError(code: "aac", message: "start needs bitRate and sampleRate", details: nil))
        return
      }
      run(result) { [self] in
        try startSession(bitRate: bitRate, sampleRate: sampleRate)
        return nil
      }
    case "encode":
      guard let typed = call.arguments as? FlutterStandardTypedData else {
        result(FlutterError(code: "aac", message: "encode needs a byte array of PCM", details: nil))
        return
      }
      let pcm = typed.data
      run(result) { [self] in try encode(pcm) }
    case "finish":
      run(result) { [self] in try finish() }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func run(_ result: @escaping FlutterResult, _ block: @escaping () throws -> [Data]?) {
    queue.async {
      do {
        let units = try block()
        let value: Any? = units.map { $0.map { FlutterStandardTypedData(bytes: $0) } }
        DispatchQueue.main.async { result(value) }
      } catch {
        // A converter that threw is not reusable; the next start opens a new one.
        self.session = nil
        self.pending = Data()
        NSLog("[FlycommAac] AAC encoder failed: \(error.localizedDescription)")
        DispatchQueue.main.async {
          result(FlutterError(code: "aac", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  func startSession(bitRate: Int, sampleRate: Int) throws {
    // A session left open (the previous burst never reached `finish`) is closed
    // by replacing it.
    session = nil
    pending = Data()

    guard
      let inputFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16,
        sampleRate: Double(sampleRate),
        channels: 1,
        interleaved: true)
    else { throw AacError.format("could not build the PCM input format") }

    var description = AudioStreamBasicDescription(
      mSampleRate: Double(sampleRate),
      mFormatID: kAudioFormatMPEG4AAC,
      mFormatFlags: AudioFormatFlags(MPEG4ObjectID.AAC_LC.rawValue),
      mBytesPerPacket: 0,
      mFramesPerPacket: AacEncoderChannel.framesPerPacket,
      mBytesPerFrame: 0,
      mChannelsPerFrame: 1,
      mBitsPerChannel: 0,
      mReserved: 0)
    guard let outputFormat = AVAudioFormat(streamDescription: &description) else {
      throw AacError.format("could not build the AAC output format")
    }
    guard let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
      throw AacError.format("no AAC converter for \(sampleRate) Hz mono")
    }

    // Spec of 2026-12-03, section 11, test 2: which bit rates the converter
    // accepts, and which one we got.
    let applicable = converter.applicableEncodeBitRates?.map { $0.intValue } ?? []
    var chosen = converter.bitRate
    if let nearest = applicable.min(by: { abs($0 - bitRate) < abs($1 - bitRate) }) {
      chosen = nearest
      converter.bitRate = nearest
    }
    NSLog(
      "[FlycommAac] AAC encoder: applicable bit rates \(applicable), requested \(bitRate) bps, "
        + "chosen \(chosen) bps, converter reports \(converter.bitRate) bps, \(sampleRate) Hz")

    session = Session(converter: converter, inputFormat: inputFormat, outputFormat: outputFormat)
  }

  func encode(_ pcm: Data) throws -> [Data] {
    guard session != nil else { throw AacError.state("encode before start") }
    pending.append(pcm)
    return try convert(finishing: false)
  }

  func finish() throws -> [Data] {
    guard session != nil else { return [] }
    defer {
      session = nil
      pending = Data()
    }
    // A trailing odd byte is not a whole sample.
    if pending.count % AacEncoderChannel.bytesPerSample != 0 {
      pending = pending.prefix(pending.count - 1)
    }
    return try convert(finishing: true)
  }

  /// Runs the converter over the pending PCM. While not finishing, only whole
  /// 1024-sample frames are fed. When finishing, the partial tail goes in too,
  /// followed by end of stream, and the converter is drained until it says it
  /// is done.
  private func convert(finishing: Bool) throws -> [Data] {
    guard let session = session else { throw AacError.state("no open session") }
    let frameBytes = Int(AacEncoderChannel.framesPerPacket) * AacEncoderChannel.bytesPerSample
    var units: [Data] = []

    for _ in 0..<AacEncoderChannel.maxConvertCalls {
      // Not enough pending for another frame is the normal way out, even when
      // the last `convert` filled the output buffer exactly.
      if !finishing && pending.count < frameBytes { return units }

      let output = AVAudioCompressedBuffer(
        format: session.outputFormat,
        packetCapacity: AacEncoderChannel.packetsPerCall,
        maximumPacketSize: session.converter.maximumOutputPacketSize)

      var convertError: NSError?
      let status = session.converter.convert(to: output, error: &convertError) { _, inputStatus in
        let take = min(self.pending.count, frameBytes)
        if take >= frameBytes || (finishing && take > 0) {
          let frames = AVAudioFrameCount(take / AacEncoderChannel.bytesPerSample)
          guard let buffer = AVAudioPCMBuffer(pcmFormat: session.inputFormat, frameCapacity: frames),
            let samples = buffer.int16ChannelData
          else {
            inputStatus.pointee = .noDataNow
            return nil
          }
          buffer.frameLength = frames
          self.pending.prefix(take).withUnsafeBytes { raw in
            if let base = raw.baseAddress {
              memcpy(samples[0], base, take)
            }
          }
          self.pending = Data(self.pending.dropFirst(take))
          inputStatus.pointee = .haveData
          return buffer
        }
        inputStatus.pointee = finishing ? .endOfStream : .noDataNow
        return nil
      }

      if status == .error {
        throw convertError ?? AacError.state("AVAudioConverter failed without an error")
      }

      let packets = output.packetCount
      if packets > 0, let descriptions = output.packetDescriptions {
        for index in 0..<Int(packets) {
          let description = descriptions[index]
          let start = Int(description.mStartOffset)
          let size = Int(description.mDataByteSize)
          if size > 0 {
            units.append(Data(bytes: output.data.advanced(by: start), count: size))
          }
        }
      }

      switch status {
      case .haveData:
        // The output buffer filled up: ask again, unless nothing came out.
        if packets == 0 { return units }
      case .endOfStream:
        return units
      default:
        // `inputRanDry`: everything fed so far is consumed.
        return units
      }
    }
    throw AacError.state("AAC converter did not settle")
  }
}

private enum AacError: LocalizedError {
  case format(String)
  case state(String)

  var errorDescription: String? {
    switch self {
    case .format(let message), .state(let message): return message
    }
  }
}
