import 'dart:typed_data';

const _adtsHeaderLength = 7;

/// Prefixes a raw AAC-LC access unit with its 7-byte ADTS header (MPEG-4, no
/// CRC, LC profile, 16 kHz, mono).
///
/// ADTS frames concatenate into a valid stream, which is why a speech burst can
/// be cut at any frame boundary and still play.
Uint8List adtsFrame(Uint8List accessUnit) {
  // frame_length is 13 bits and counts the header itself.
  final length = accessUnit.length + _adtsHeaderLength;
  assert(length < (1 << 13), 'access unit too large for an ADTS frame');

  final frame = Uint8List(length)
    // syncword 0xFFF, ID 0 (MPEG-4), layer 00, protection_absent 1
    ..[0] = 0xFF
    ..[1] = 0xF1
    // profile 1 (LC = object type 2 - 1), sampling index 8 (16000 Hz),
    // private 0, channel configuration 1 (high bit)
    ..[2] = (1 << 6) | (8 << 2)
    // channel configuration 1 (low bits), original/home/copyright 0,
    // frame_length bits 12..11
    ..[3] = (1 << 6) | (length >> 11)
    // frame_length bits 10..3
    ..[4] = (length >> 3) & 0xFF
    // frame_length bits 2..0, buffer_fullness 0x7FF (VBR) high 5 bits
    ..[5] = ((length & 0x7) << 5) | 0x1F
    // buffer_fullness low 6 bits, raw_data_blocks 0
    ..[6] = 0xFC
    ..setAll(_adtsHeaderLength, accessUnit);

  return frame;
}
