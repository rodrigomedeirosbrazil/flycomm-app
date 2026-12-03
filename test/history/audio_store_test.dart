import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flycomm/audio/audio_format.dart';
import 'package:flycomm/history/audio_store.dart';

void main() {
  late Directory temp;
  late AudioStore store;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('flycomm-audio-store');
    store = AudioStore(temp);
  });

  tearDown(() => temp.deleteSync(recursive: true));

  test('AAC is written with the .aac extension and is found', () async {
    final path = await store.write(
      'm-1',
      Uint8List.fromList([1, 2, 3]),
      format: AudioFormat.aac,
    );

    expect(path, '${temp.path}/m-1.aac');
    expect(path, store.pathFor('m-1', AudioFormat.aac));
    expect(store.find('m-1'), path);
    expect(store.has('m-1'), isTrue);
    expect(File(path).readAsBytesSync(), [1, 2, 3]);
  });

  test('WAV is written with the .wav extension and is found', () async {
    final path = await store.write(
      'm-2',
      Uint8List.fromList([9]),
      format: AudioFormat.wav,
    );

    expect(path, '${temp.path}/m-2.wav');
    expect(store.find('m-2'), path);
  });

  test('history recorded by the old app, as .wav, is still found', () {
    // The previous app wrote `<id>.wav` straight into the directory, with no
    // notion of format.
    File('${temp.path}/old-1.wav').writeAsBytesSync([0, 0]);

    expect(store.find('old-1'), '${temp.path}/old-1.wav');
    expect(store.has('old-1'), isTrue);
  });

  test('when both exist, .aac wins over .wav', () {
    File('${temp.path}/both.wav').writeAsBytesSync([0]);
    File('${temp.path}/both.aac').writeAsBytesSync([1]);

    expect(store.find('both'), '${temp.path}/both.aac');
  });

  test('without a file, find is null and has is false', () {
    expect(store.find('nothing'), isNull);
    expect(store.has('nothing'), isFalse);
  });
}
