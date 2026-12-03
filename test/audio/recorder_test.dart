import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flycomm/audio/aac_encoder.dart';
import 'package:flycomm/audio/adts.dart';
import 'package:flycomm/audio/aac_segmenter.dart';
import 'package:flycomm/audio/audio_format.dart';
import 'package:flycomm/audio/recorder.dart';
import 'package:record/record.dart';

/// Hands the test the PCM stream, so it decides what the microphone "says".
class _FakeAudioRecorder implements AudioRecorder {
  /// The stream of the current speech. Each `startStream` opens a new one, as
  /// the real package does.
  var pcm = StreamController<Uint8List>();

  @override
  Future<bool> hasPermission({bool request = true}) async => true;

  @override
  RecordIos? get ios => null;

  @override
  Future<Stream<Uint8List>> startStream(RecordConfig config) async {
    final error = startError;
    if (error != null) {
      startError = null;
      throw error;
    }
    pcm = StreamController<Uint8List>();
    return pcm.stream;
  }

  var stops = 0;

  /// Makes the next `startStream` fail, as iOS does when asked to start
  /// recording from the background.
  Object? startError;

  @override
  Future<String?> stop() async {
    stops++;
    return null;
  }

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// One frame per 2048 bytes of PCM (1024 samples), with the frame's number as
/// content. `finish` returns one extra frame, `[255]`.
class _FakeEncoder implements AacEncoder {
  final startedWith = <int>[];
  var _counter = 0;
  var _carried = 0;
  var _calls = 0;

  /// The `encode` call (0-based) to hold until [releaseHeld].
  int? holdCall;
  final _hold = Completer<void>();

  List<Uint8List> finishFrames = [
    Uint8List.fromList([255]),
  ];

  void releaseHeld() => _hold.complete();

  /// When set, `start` waits for it: the pilot's release arrives while the
  /// encoder is still opening.
  Completer<void>? holdStart;
  var finishCalls = 0;

  @override
  Future<void> start({required int bitRate}) async {
    startedWith.add(bitRate);
    await holdStart?.future;
    _counter = 0;
    _carried = 0;
  }

  @override
  Future<List<Uint8List>> encode(Uint8List pcm) async {
    final call = _calls++;
    if (call == holdCall) await _hold.future;

    _carried += pcm.length;
    final frames = <Uint8List>[];
    while (_carried >= 2048) {
      _carried -= 2048;
      frames.add(Uint8List.fromList([_counter++]));
    }
    return frames;
  }

  @override
  Future<List<Uint8List>> finish() async {
    finishCalls++;
    return finishFrames;
  }
}

void main() {
  late _FakeAudioRecorder microphone;
  late _FakeEncoder encoder;
  late PttRecorder recorder;
  late List<CapturedSegment> segments;

  setUp(() {
    microphone = _FakeAudioRecorder();
    encoder = _FakeEncoder();
    recorder = PttRecorder(
      segmentMax: const Duration(seconds: 5),
      bitRate: 24000,
      serverNow: () => DateTime.utc(2026, 12, 3, 12),
      recorder: microphone,
      encoder: encoder,
      activateSession: () async {},
    );
    segments = [];
    recorder.segments.listen(segments.add);
  });

  Uint8List chunk() => Uint8List(2048);

  Future<void> speak(int chunks) async {
    for (var i = 0; i < chunks; i++) {
      microphone.pcm.add(chunk());
    }
    await pumpEventQueue();
  }

  test('uma fala de 200 quadros vira segmentos de 78, 78 e a cauda', () async {
    await recorder.start();
    await speak(200);
    await recorder.stop();
    await pumpEventQueue();

    expect(segments, hasLength(3));
    // 200 frames from the encoder, plus the [255] from finish: 78 + 78 + 45.
    final counts = [78, 78, 45];
    expect(
      segments.map((s) => s.durationMs),
      counts.map(durationMsOfFrames).toList(),
    );

    expect(segments.map((s) => s.burstId).toSet(), hasLength(1));
    expect(segments.map((s) => s.index), [0, 1, 2]);
    expect(segments.map((s) => s.format).toSet(), {AudioFormat.aac});

    var next = 0;
    for (var i = 0; i < segments.length; i++) {
      final expected = BytesBuilder();
      for (var f = 0; f < counts[i]; f++, next++) {
        expected.add(adtsFrame(Uint8List.fromList([next == 200 ? 255 : next])));
      }
      expect(segments[i].audioBytes, expected.takeBytes());
    }
  });

  test('os segmentos nunca passam de segment_max', () async {
    await recorder.start();
    await speak(200);
    await recorder.stop();
    await pumpEventQueue();

    final max = const Duration(seconds: 5).inMilliseconds;
    expect(segments.every((s) => s.durationMs <= max), isTrue);
    expect(framesPerSegment(const Duration(seconds: 5)), 78);
  });

  test(
    'soltar o PTT com encode em voo não perde nem embaralha quadros',
    () async {
      encoder.holdCall = 4; // the fifth and last chunk
      await recorder.start();
      microphone.pcm
        ..add(chunk())
        ..add(chunk())
        ..add(chunk())
        ..add(chunk())
        ..add(chunk());
      await pumpEventQueue();

      var stopped = false;
      final stopping = recorder.stop().then((_) => stopped = true);
      await pumpEventQueue();

      expect(stopped, isFalse, reason: 'stop waits for the encode in flight');
      expect(segments, isEmpty);

      encoder.releaseHeld();
      await stopping;
      await pumpEventQueue();

      expect(segments, hasLength(1));
      final expected = BytesBuilder();
      for (final n in [0, 1, 2, 3, 4, 255]) {
        expected.add(adtsFrame(Uint8List.fromList([n])));
      }
      expect(
        segments.single.audioBytes,
        expected.takeBytes(),
        reason: 'the in-flight chunk lands before the flush frame',
      );
    },
  );

  test('toque rápido sem quadro nenhum não sobe segmento', () async {
    encoder.finishFrames = [];

    await recorder.start();
    await recorder.stop();
    await pumpEventQueue();

    expect(segments, isEmpty);
  });

  test(
    'toque rápido em que o finish devolve quadros vira um segmento normal',
    () async {
      await recorder.start();
      microphone.pcm.add(Uint8List(512)); // less than one frame
      await pumpEventQueue();
      await recorder.stop();
      await pumpEventQueue();

      expect(segments, hasLength(1));
      expect(segments.single.audioBytes, adtsFrame(Uint8List.fromList([255])));
      expect(segments.single.durationMs, durationMsOfFrames(1));
    },
  );

  test('cada fala abre o encoder de novo, com a taxa do servidor', () async {
    await recorder.start();
    await speak(3);
    await recorder.stop();

    await recorder.start();
    await speak(3);
    await recorder.stop();
    await pumpEventQueue();

    expect(encoder.startedWith, [24000, 24000]);
    expect(segments, hasLength(2));
    expect(segments[0].burstId, isNot(segments[1].burstId));
    expect(segments.map((s) => s.index), [0, 0]);
  });

  test('soltar o PTT enquanto o encoder ainda abre fecha a captura', () async {
    encoder.holdStart = Completer<void>();

    final starting = recorder.start();
    await pumpEventQueue();
    final stopping = recorder.stop();
    await pumpEventQueue();

    encoder.holdStart!.complete();
    await starting;
    await stopping;
    await pumpEventQueue();

    expect(recorder.isRecording, isFalse, reason: 'the release must not be lost');
    expect(microphone.stops, 1);
    expect(encoder.finishCalls, 1);
  });

  test('apertar de novo enquanto o stop descarrega não mistura as falas',
      () async {
    final errors = <Object>[];
    recorder.segments.listen((_) {}, onError: errors.add);

    encoder.holdCall = 4; // the last chunk of the first speech
    await recorder.start();
    for (var i = 0; i < 5; i++) {
      microphone.pcm.add(chunk());
    }
    await pumpEventQueue();

    final stopping = recorder.stop();
    final starting = recorder.start(); // the pilot presses again right away
    await pumpEventQueue();

    expect(
      encoder.startedWith,
      hasLength(1),
      reason: 'the second speech waits for the first to be flushed',
    );

    encoder.releaseHeld();
    await stopping;
    await starting;

    await speak(3);
    await recorder.stop();
    await pumpEventQueue();

    expect(errors, isEmpty);
    expect(segments, hasLength(2));
    expect(segments[0].burstId, isNot(segments[1].burstId));

    final first = BytesBuilder();
    for (final n in [0, 1, 2, 3, 4, 255]) {
      first.add(adtsFrame(Uint8List.fromList([n])));
    }
    expect(segments[0].audioBytes, first.takeBytes());

    final second = BytesBuilder();
    for (final n in [0, 1, 2, 255]) {
      second.add(adtsFrame(Uint8List.fromList([n])));
    }
    expect(segments[1].audioBytes, second.takeBytes());
  });

  test('captura que não abre não deixa o gravador preso em "gravando"',
      () async {
    microphone.startError = StateError('background start refused');

    await expectLater(recorder.start(), throwsStateError);

    expect(recorder.isRecording, isFalse);
    expect(encoder.finishCalls, 1, reason: 'the encoder session is closed');

    // The next press opens a capture normally.
    await recorder.start();
    expect(recorder.isRecording, isTrue);
    await speak(3);
    await recorder.stop();
    await pumpEventQueue();

    expect(segments, hasLength(1));
    expect(encoder.startedWith, [24000, 24000]);
  });
}
