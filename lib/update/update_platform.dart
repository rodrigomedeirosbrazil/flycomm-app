import 'dart:io';

import 'package:flutter/services.dart';

class InstalledVersion {
  const InstalledVersion({required this.versionCode, required this.versionName});

  final int versionCode;
  final String versionName;
}

/// O que só o nativo faz na atualização: ler a versão instalada, checar e pedir
/// a autorização de instalar apps desconhecidos, e entregar o APK ao instalador.
abstract class UpdatePlatform {
  Future<InstalledVersion> installedVersion();

  Future<bool> canInstall();

  /// Abre a tela "instalar apps desconhecidos" do flycomm e completa quando o
  /// piloto volta, com o valor de [canInstall] daquele momento.
  Future<bool> requestInstallPermission();

  Future<void> install(File apk);
}

/// Implementação pelo canal `flycomm/update` (Android).
class MethodChannelUpdatePlatform implements UpdatePlatform {
  static const _channel = MethodChannel('flycomm/update');

  @override
  Future<InstalledVersion> installedVersion() async {
    final map = await _channel.invokeMapMethod<String, Object?>('installedVersion');
    if (map == null) {
      throw PlatformException(code: 'update', message: 'sem versão instalada');
    }
    return InstalledVersion(
      versionCode: (map['versionCode'] as num).toInt(),
      versionName: map['versionName'] as String,
    );
  }

  @override
  Future<bool> canInstall() async =>
      await _channel.invokeMethod<bool>('canInstall') ?? false;

  @override
  Future<bool> requestInstallPermission() async =>
      await _channel.invokeMethod<bool>('requestInstallPermission') ?? false;

  @override
  Future<void> install(File apk) =>
      _channel.invokeMethod<void>('install', {'path': apk.path});
}
