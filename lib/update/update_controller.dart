import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'apk_download.dart';
import 'github_release.dart';
import 'update_platform.dart';

sealed class UpdateState {
  const UpdateState();
}

/// Também significa "ainda não verificado".
class UpToDate extends UpdateState {
  const UpToDate();
}

class Available extends UpdateState {
  const Available(this.release);
  final AvailableRelease release;
}

class Downloading extends UpdateState {
  const Downloading(this.release, this.received, this.total);
  final AvailableRelease release;
  final int received;
  final int total;
}

class ReadyToInstall extends UpdateState {
  const ReadyToInstall(this.release, this.apk);
  final AvailableRelease release;
  final File apk;
}

enum UpdateRefusal { uploadsPending, permissionDenied }

/// O arquivo baixado não bate com o SHA-256 do release.
class ApkCorrupted implements Exception {
  const ApkCorrupted();

  @override
  String toString() => 'ApkCorrupted';
}

typedef ApkDownloader = Future<void> Function({
  required Uri url,
  required File to,
  required void Function(int received, int total) onProgress,
  required CancelToken cancel,
});

/// Máquina de estados da atualização. Nunca chama `platform.install` fora de
/// [install], que só roda a partir de um toque do piloto.
class UpdateController extends ChangeNotifier {
  UpdateController({
    required Future<AvailableRelease> Function() fetchLatest,
    required UpdatePlatform platform,
    required ValueListenable<int> pendingUploads,
    required Directory updatesDir,
    required ApkDownloader download,
    Future<bool> Function(File, String)? verify,
  })  : _fetchLatest = fetchLatest,
        _platform = platform,
        _pending = pendingUploads,
        _dir = updatesDir,
        _download = download,
        _verify = verify ?? sha256Matches {
    _pending.addListener(notifyListeners);
  }

  final Future<AvailableRelease> Function() _fetchLatest;
  final UpdatePlatform _platform;
  final ValueListenable<int> _pending;
  final Directory _dir;
  final ApkDownloader _download;
  final Future<bool> Function(File, String) _verify;

  UpdateState _state = const UpToDate();
  InstalledVersion? _installed;
  bool _dismissed = false;
  bool _starting = false;
  CancelToken? _cancel;

  UpdateState get state => _state;
  InstalledVersion? get installed => _installed;
  bool get dismissed => _dismissed;
  bool get blockedByUploads => _pending.value > 0;

  @override
  void dispose() {
    _pending.removeListener(notifyListeners);
    super.dispose();
  }

  void _set(UpdateState s) {
    _state = s;
    notifyListeners();
  }

  File _fileFor(int versionCode) => File('${_dir.path}/$versionCode.apk');

  Future<void> checkOnStart() async {
    try {
      final installed = await _platform.installedVersion();
      _installed = installed;
      await _sweep(keep: null, installedCode: installed.versionCode);
      final latest = await _fetchLatest();
      await _adopt(latest, installed.versionCode, fromDisk: true);
    } catch (_) {
      // Falha silenciosa: tenta de novo na próxima abertura.
    }
  }

  Future<AvailableRelease?> checkManually() async {
    final installed = _installed ?? await _platform.installedVersion();
    _installed = installed;
    final latest = await _fetchLatest();
    if (latest.versionCode <= installed.versionCode) {
      if (_state is Available) _set(const UpToDate());
      return null;
    }
    _dismissed = false;
    final s = _state;
    final sameBusy = (s is Downloading && s.release.versionCode == latest.versionCode) ||
        (s is ReadyToInstall && s.release.versionCode == latest.versionCode);
    if (sameBusy) {
      notifyListeners();
    } else {
      await _adopt(latest, installed.versionCode, fromDisk: true);
    }
    return latest;
  }

  /// Decide o estado para [latest]; apaga do disco o que não serve.
  Future<void> _adopt(AvailableRelease latest, int installedCode,
      {required bool fromDisk}) async {
    if (latest.versionCode <= installedCode) {
      await _sweep(keep: null, installedCode: installedCode);
      _set(const UpToDate());
      return;
    }
    await _sweep(keep: latest.versionCode, installedCode: installedCode);
    final cached = _fileFor(latest.versionCode);
    if (fromDisk && await cached.exists()) {
      if (await _verify(cached, latest.sha256)) {
        _set(ReadyToInstall(latest, cached));
        return;
      }
      await cached.delete();
    }
    _set(Available(latest));
  }

  /// Apaga APKs (e `.part`) que não sejam o [keep]; sem [keep], os que não são
  /// mais novos que o instalado.
  Future<void> _sweep({required int? keep, required int installedCode}) async {
    if (!await _dir.exists()) return;
    final pattern = RegExp(r'^(\d+)\.apk(\.part)?$');
    await for (final e in _dir.list()) {
      if (e is! File) continue;
      final m = pattern.firstMatch(e.uri.pathSegments.last);
      if (m == null) continue;
      final code = int.parse(m.group(1)!);
      final isPart = m.group(2) != null;
      final stale = keep == null ? code <= installedCode : code != keep || isPart;
      if (stale) await e.delete();
    }
  }

  /// A UI pergunta antes de abrir a explicação da permissão.
  Future<bool> canInstall() => _platform.canInstall();

  void dismiss() {
    _dismissed = true;
    notifyListeners();
  }

  Future<UpdateRefusal?> startUpdate() async {
    final s = _state;
    if (s is! Available || _starting) return null;
    if (blockedByUploads) return UpdateRefusal.uploadsPending;
    final release = s.release;
    _starting = true;
    try {
      if (!await _platform.canInstall()) {
        if (!await _platform.requestInstallPermission()) {
          return UpdateRefusal.permissionDenied;
        }
      }
      final cancel = CancelToken();
      _cancel = cancel;
      final target = _fileFor(release.versionCode);
      _set(Downloading(release, 0, release.sizeBytes));
      try {
        await _download(
          url: release.apkUrl,
          to: target,
          onProgress: (received, total) {
            if (cancel.isCancelled) return;
            _set(Downloading(release, received, total > 0 ? total : release.sizeBytes));
          },
          cancel: cancel,
        );
      } catch (e) {
        await _deleteQuietly(target);
        _set(Available(release));
        if (cancel.isCancelled) return null;
        rethrow;
      } finally {
        _cancel = null;
      }
      if (cancel.isCancelled) {
        await _deleteQuietly(target);
        _set(Available(release));
        return null;
      }
      if (!await _verify(target, release.sha256)) {
        await _deleteQuietly(target);
        _set(Available(release));
        throw const ApkCorrupted();
      }
      _set(ReadyToInstall(release, target));
      return null;
    } finally {
      _starting = false;
    }
  }

  Future<void> _deleteQuietly(File f) async {
    try {
      if (await f.exists()) await f.delete();
      final part = File('${f.path}.part');
      if (await part.exists()) await part.delete();
    } catch (_) {}
  }

  void cancelDownload() => _cancel?.cancel('cancelado pelo piloto');

  Future<UpdateRefusal?> install() async {
    final s = _state;
    if (s is! ReadyToInstall) return null;
    if (blockedByUploads) return UpdateRefusal.uploadsPending;
    await _platform.install(s.apk);
    return null;
  }
}
