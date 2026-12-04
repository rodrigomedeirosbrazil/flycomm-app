import 'release_version.dart';

/// Release do GitHub com tudo que o app precisa para baixar e conferir o APK.
class AvailableRelease {
  const AvailableRelease({
    required this.tag,
    required this.versionCode,
    required this.apkUrl,
    required this.sizeBytes,
    required this.sha256,
  });

  final String tag;
  final int versionCode;
  final Uri apkUrl;
  final int sizeBytes;

  /// Hex minúsculo, sem o prefixo `sha256:`.
  final String sha256;
}

/// Lê o JSON de `releases/latest`. `null` quando o release não tem a forma
/// esperada: tag fora do padrão, zero ou mais de um `.apk`, ou `digest`
/// ausente ou que não seja sha256. Nada disso é instalável com segurança.
AvailableRelease? parseLatestRelease(Map<String, dynamic> json) {
  final tag = json['tag_name'];
  if (tag is! String) return null;
  final versionCode = versionCodeFromTag(tag);
  if (versionCode == null) return null;

  final assets = json['assets'];
  if (assets is! List) return null;
  final apks = assets
      .whereType<Map<String, dynamic>>()
      .where((a) => (a['name'] as Object?).toString().endsWith('.apk'))
      .toList();
  if (apks.length != 1) return null;
  final apk = apks.single;

  final url = apk['browser_download_url'];
  final size = apk['size'];
  final digest = apk['digest'];
  if (url is! String || size is! int || digest is! String) return null;
  const prefix = 'sha256:';
  if (!digest.startsWith(prefix)) return null;
  final hex = digest.substring(prefix.length).toLowerCase();
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hex)) return null;
  final uri = Uri.tryParse(url);
  if (uri == null) return null;

  return AvailableRelease(
    tag: tag,
    versionCode: versionCode,
    apkUrl: uri,
    sizeBytes: size,
    sha256: hex,
  );
}
