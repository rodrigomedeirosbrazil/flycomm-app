import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../audio/audio_format.dart';

/// Os arquivos de áudio do histórico, no dispositivo. Permanentes: o servidor
/// apaga o blob quando todos confirmaram ou em `blob_ttl_ms`, e o que fica é
/// isto.
///
/// O arquivo leva a extensão do formato da fala. O histórico gravado antes da
/// troca para AAC está em `.wav` e continua tocando para sempre, por isso
/// [find] procura as duas.
class AudioStore {
  AudioStore(this._root);

  final Directory _root;

  static Future<AudioStore> open() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/audio');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return AudioStore(dir);
  }

  /// Where a message of [format] is stored.
  String pathFor(String messageId, String format) =>
      '${_root.path}/$messageId.${AudioFormat.extensionFor(format)}';

  /// The stored file of [messageId]: the `.aac` if there is one, else the
  /// legacy `.wav`, else `null`.
  String? find(String messageId) {
    for (final format in [AudioFormat.aac, AudioFormat.wav]) {
      final path = pathFor(messageId, format);
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  bool has(String messageId) => find(messageId) != null;

  Future<String> write(
    String messageId,
    Uint8List bytes, {
    required String format,
  }) async {
    final file = File(pathFor(messageId, format));
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }
}
