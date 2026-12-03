import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flycomm/audio/aac_segmenter.dart';

void main() {
  test('5 s de teto são 78 quadros, 4992 ms', () {
    expect(framesPerSegment(const Duration(seconds: 5)), 78);
    expect(durationMsOfFrames(78), 4992);
  });

  test('fecha a cada 78 e guarda o resto', () {
    final s = AacSegmenter(framesPerSegment: 78);
    final closed = s.add(
      List.generate(200, (i) => Uint8List.fromList([i % 256])),
    );

    expect(closed.map((seg) => seg.length), [78, 78]);
    expect(s.close()!.length, 44);
  });

  test('exatamente 78 quadros: um segmento e nenhuma cauda', () {
    final s = AacSegmenter(framesPerSegment: 78);
    expect(s.add(List.filled(78, Uint8List(1))).length, 1);
    expect(s.close(), isNull);
  });

  test('a ordem dos quadros sobrevive a pedaços pequenos', () {
    final s = AacSegmenter(framesPerSegment: 3);
    final out = [
      ...s.add([
        Uint8List.fromList([1]),
      ]),
      ...s.add([
        Uint8List.fromList([2]),
        Uint8List.fromList([3]),
        Uint8List.fromList([4]),
      ]),
    ];
    expect(out.single.map((f) => f.single), [1, 2, 3]);
    expect(s.close()!.single.single, 4);
  });
}
