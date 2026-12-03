/// The two `format` strings a message can carry, and the file extension each
/// one is stored under.
///
/// New speech is AAC-LC in ADTS. The old WAV format keeps playing forever:
/// everything recorded before the switch is in the history as WAV, and the demo
/// server writes `wav/pcm16/16000`.
abstract final class AudioFormat {
  static const aac = 'aac-lc-adts-16k';
  static const wav = 'wav-pcm16-16k';

  /// `aac` for any AAC format, `wav` for everything else.
  static String extensionFor(String format) =>
      format.startsWith('aac') ? 'aac' : 'wav';
}

/// An AAC-LC frame always carries 1024 samples per channel.
const samplesPerAacFrame = 1024;
