import 'dart:typed_data';

import 'audio_format.dart';
import 'wav.dart';

/// How many whole AAC frames fit in [segmentMax]: the largest multiple of 1024
/// samples that does not exceed it (78 frames, 4992 ms, for 5 s).
int framesPerSegment(Duration segmentMax) =>
    segmentMax.inMicroseconds * sampleRate ~/ (1000000 * samplesPerAacFrame);

/// Duration of [frames] AAC frames, in whole milliseconds.
int durationMsOfFrames(int frames) =>
    frames * samplesPerAacFrame * 1000 ~/ sampleRate;

/// Closes a segment every [framesPerSegment] AAC frames.
///
/// Same contract as the PCM segmenter it replaces: the cut is in the metadata,
/// never in the audio. [add] returns the segments this chunk closed and keeps
/// the rest for the next one; the caller never stops capturing because a
/// segment closed.
class AacSegmenter {
  AacSegmenter({required this.framesPerSegment}) : assert(framesPerSegment > 0);

  final int framesPerSegment;

  final List<Uint8List> _pending = [];

  List<List<Uint8List>> add(List<Uint8List> frames) {
    final closed = <List<Uint8List>>[];

    for (final frame in frames) {
      _pending.add(frame);

      if (_pending.length == framesPerSegment) {
        closed.add(List.of(_pending));
        _pending.clear();
      }
    }

    return closed;
  }

  /// The last, partial segment, when the pilot releases the PTT. Null if
  /// nothing is left.
  List<Uint8List>? close() {
    if (_pending.isEmpty) return null;

    final tail = List.of(_pending);
    _pending.clear();

    return tail;
  }
}
