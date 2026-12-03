import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flycomm/audio/adts.dart';
import 'package:flycomm/audio/audio_format.dart';

void main() {
  test('cabeçalho ADTS de um access unit de 100 bytes', () {
    final frame = adtsFrame(Uint8List(100));

    expect(frame.length, 107);
    // syncword, MPEG-4, sem CRC
    expect(frame.sublist(0, 2), [0xFF, 0xF1]);
    // perfil LC (1), índice de taxa 16 kHz (8), canal 1
    expect(frame[2], 0x60);
    expect(frame[3], 0x40 | (107 >> 11));
    expect(frame[4], (107 >> 3) & 0xFF);
    expect(frame[5], ((107 & 0x7) << 5) | 0x1F);
    expect(frame[6], 0xFC);
  });

  test('o access unit vem intacto depois do cabeçalho', () {
    final au = Uint8List.fromList(List.generate(30, (i) => i));
    expect(adtsFrame(au).sublist(7), au);
  });

  test('formato e extensão', () {
    expect(AudioFormat.extensionFor('aac-lc-adts-16k'), 'aac');
    expect(AudioFormat.extensionFor('wav-pcm16-16k'), 'wav');
    expect(AudioFormat.extensionFor('wav/pcm16/16000'), 'wav');
  });
}
