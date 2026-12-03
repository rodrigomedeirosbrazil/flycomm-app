import 'package:flutter/services.dart';

import 'wav.dart';

/// One AAC-LC encoding session: PCM in, raw access units out.
///
/// A session is one speech burst. [start] opens it, [encode] feeds PCM as the
/// microphone delivers it, and [finish] flushes what the codec still holds and
/// closes it. One session at a time. A new encoder per segment would insert
/// ~130 ms of priming silence at the start of each one, so the caller keeps one
/// open for the whole burst.
///
/// Access units come back raw, without ADTS, in order. A call may return an
/// empty list: the codec has latency, and the first PCM often yields nothing.
abstract class AacEncoder {
  Future<void> start({required int bitRate});

  /// [pcm] is 16-bit little-endian mono at 16 kHz.
  Future<List<Uint8List>> encode(Uint8List pcm);

  Future<List<Uint8List>> finish();
}

/// The native encoder: MediaCodec on Android, AudioConverter on iOS, behind the
/// `flycomm/aac` method channel.
class PlatformAacEncoder implements AacEncoder {
  static const _channel = MethodChannel('flycomm/aac');

  @override
  Future<void> start({required int bitRate}) => _channel.invokeMethod<void>(
    'start',
    {'bitRate': bitRate, 'sampleRate': sampleRate},
  );

  @override
  Future<List<Uint8List>> encode(Uint8List pcm) async =>
      await _channel.invokeListMethod<Uint8List>('encode', pcm) ?? const [];

  @override
  Future<List<Uint8List>> finish() async =>
      await _channel.invokeListMethod<Uint8List>('finish') ?? const [];
}
