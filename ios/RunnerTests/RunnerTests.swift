import Flutter
import UIKit
import XCTest

@testable import Runner

/// A messenger that goes nowhere: the tests call the encoder directly, the
/// channel only needs something to register its handler on.
private final class NullMessenger: NSObject, FlutterBinaryMessenger {
  func send(onChannel channel: String, message: Data?) {}
  func send(onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply? = nil) {}
  func setMessageHandlerOnChannel(
    _ channel: String, binaryMessageHandler handler: FlutterBinaryMessageHandler? = nil
  ) -> FlutterBinaryMessengerConnection { 0 }
  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}
}

class RunnerTests: XCTestCase {
  private let sampleRate = 16_000
  private let bytesPerFrame = 1024 * 2

  private func makeEncoder() -> AacEncoderChannel {
    AacEncoderChannel(messenger: NullMessenger())
  }

  /// A 440 Hz tone, 16-bit little-endian mono, so the converter has something
  /// real to encode.
  private func pcm(frames: Int) -> Data {
    var data = Data(capacity: frames * 2)
    for i in 0..<(frames * 1024) {
      let sample = Int16(8000 * sin(2 * Double.pi * 440 * Double(i) / Double(sampleRate)))
      withUnsafeBytes(of: sample.littleEndian) { data.append(contentsOf: $0) }
    }
    return data
  }

  /// One `encode` call with a whole-frame chunk must not fail, whatever its
  /// size: 8, 9, 16 and 32 frames are the sizes that fill the converter's
  /// 8-packet output buffer and leave less than a frame pending.
  func testEncodeAcceptsChunksThatFillTheOutputBuffer() throws {
    for frames in [1, 7, 8, 9, 16, 17, 32, 40] {
      let encoder = makeEncoder()
      try encoder.onQueue { try encoder.startSession(bitRate: 24_000, sampleRate: sampleRate) }

      let chunk = pcm(frames: frames)
      XCTAssertEqual(chunk.count, frames * bytesPerFrame)
      var units = try encoder.onQueue { try encoder.encode(chunk) }
      units += try encoder.onQueue { try encoder.finish() }

      // One access unit per frame, plus the encoder's priming delay.
      XCTAssertGreaterThanOrEqual(units.count, frames, "frames: \(frames)")
      XCTAssertTrue(units.allSatisfy { !$0.isEmpty })
    }
  }

  /// Chunks of any size, fed back to back, must yield the same access units
  /// as the same PCM fed in one piece.
  func testChunkingDoesNotChangeTheOutputCount() throws {
    let whole = pcm(frames: 24)

    let one = makeEncoder()
    try one.onQueue { try one.startSession(bitRate: 24_000, sampleRate: sampleRate) }
    var expected = try one.onQueue { try one.encode(whole) }
    expected += try one.onQueue { try one.finish() }

    let many = makeEncoder()
    try many.onQueue { try many.startSession(bitRate: 24_000, sampleRate: sampleRate) }
    var actual: [Data] = []
    var offset = 0
    for size in [1000, 4096, 777, 16_384, 3000, 100_000] where offset < whole.count {
      let end = min(offset + size, whole.count)
      let part = whole.subdata(in: offset..<end)
      actual += try many.onQueue { try many.encode(part) }
      offset = end
    }
    actual += try many.onQueue { try many.finish() }

    XCTAssertEqual(actual.count, expected.count)
  }
}
