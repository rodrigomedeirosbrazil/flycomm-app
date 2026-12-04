import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

/// Baixa [url] para `<to>.part` e só renomeia para [to] no fim. Em qualquer
/// erro ou cancelamento apaga o `.part` e relança: nunca sobra arquivo que
/// pareça um download completo.
Future<void> downloadApk({
  required Dio dio,
  required Uri url,
  required File to,
  required void Function(int received, int total) onProgress,
  required CancelToken cancel,
}) async {
  final part = File('${to.path}.part');
  try {
    await part.parent.create(recursive: true);
    if (await part.exists()) await part.delete();
    await dio.download(
      url.toString(),
      part.path,
      cancelToken: cancel,
      onReceiveProgress: onProgress,
    );
    await part.rename(to.path);
  } catch (_) {
    if (await part.exists()) await part.delete();
    if (await to.exists()) await to.delete();
    rethrow;
  }
}

/// Confere o SHA-256 do arquivo em stream, sem carregá-lo inteiro na memória.
Future<bool> sha256Matches(File file, String expectedHex) async {
  final digest = await sha256.bind(file.openRead()).first;
  return digest.toString() == expectedHex.toLowerCase();
}
