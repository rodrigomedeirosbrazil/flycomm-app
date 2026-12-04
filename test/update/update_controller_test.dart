import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flycomm/update/github_release.dart';
import 'package:flycomm/update/update_controller.dart';
import 'package:flycomm/update/update_platform.dart';

class FakePlatform implements UpdatePlatform {
  FakePlatform({this.installedCode = 2026120301, this.canInstallNow = true, this.grants = true});

  int installedCode;
  bool canInstallNow;
  bool grants;
  int permissionRequests = 0;
  final installCalls = <File>[];

  @override
  Future<InstalledVersion> installedVersion() async =>
      InstalledVersion(versionCode: installedCode, versionName: 'x');

  @override
  Future<bool> canInstall() async => canInstallNow;

  @override
  Future<bool> requestInstallPermission() async {
    permissionRequests++;
    canInstallNow = grants;
    return grants;
  }

  @override
  Future<void> install(File apk) async => installCalls.add(apk);
}

AvailableRelease release(int code, {String tag = '2026-12-10.1'}) => AvailableRelease(
      tag: tag,
      versionCode: code,
      apkUrl: Uri.parse('https://example.test/$code.apk'),
      sizeBytes: 10,
      sha256: 'a' * 64,
    );

void main() {
  late Directory dir;
  late FakePlatform platform;
  late ValueNotifier<int> pending;
  late AvailableRelease latest;
  Object? fetchError;
  var downloads = 0;
  Future<void> Function(File to, void Function(int, int) onProgress, CancelToken cancel)? onDownload;
  var verifyResult = true;

  UpdateController make() => UpdateController(
        fetchLatest: () async {
          if (fetchError != null) throw fetchError!;
          return latest;
        },
        platform: platform,
        pendingUploads: pending,
        updatesDir: dir,
        download: ({required url, required to, required onProgress, required cancel}) async {
          downloads++;
          if (onDownload != null) return onDownload!(to, onProgress, cancel);
          await to.writeAsBytes([1, 2, 3]);
          onProgress(3, 3);
        },
        verify: (f, h) async => verifyResult,
      );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('upd');
    platform = FakePlatform();
    pending = ValueNotifier<int>(0);
    latest = release(2026121001);
    fetchError = null;
    downloads = 0;
    onDownload = null;
    verifyResult = true;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  File apk(int code) => File('${dir.path}/$code.apk');

  test('same or older release is UpToDate', () async {
    latest = release(2026120301);
    final c = make();
    await c.checkOnStart();
    expect(c.state, isA<UpToDate>());
    expect(c.installed?.versionCode, 2026120301);
  });

  test('newer release becomes Available', () async {
    final c = make();
    await c.checkOnStart();
    expect(c.state, isA<Available>());
  });

  test('startup check swallows failures', () async {
    fetchError = const UpdateCheckFailed('x');
    final c = make();
    await c.checkOnStart();
    expect(c.state, isA<UpToDate>());
    fetchError = StateError('boom');
    await c.checkOnStart();
    expect(c.state, isA<UpToDate>());
  });

  test('apks not newer than installed are deleted on start', () async {
    await apk(2026120301).writeAsBytes([1]);
    await apk(2026120201).writeAsBytes([1]);
    fetchError = const UpdateCheckFailed('x');
    await make().checkOnStart();
    expect(apk(2026120301).existsSync(), isFalse);
    expect(apk(2026120201).existsSync(), isFalse);
  });

  test('stale cached apk is replaced by newer release', () async {
    await apk(2026120901).writeAsBytes([1]);
    latest = release(2026121001);
    final c = make();
    await c.checkOnStart();
    expect(apk(2026120901).existsSync(), isFalse);
    expect(c.state, isA<Available>());
    expect((c.state as Available).release.versionCode, 2026121001);
  });

  test('valid cached apk goes straight to ReadyToInstall', () async {
    await apk(2026121001).writeAsBytes([1]);
    final c = make();
    await c.checkOnStart();
    expect(c.state, isA<ReadyToInstall>());
    expect(platform.installCalls, isEmpty);
  });

  test('invalid cached apk is deleted and state is Available', () async {
    await apk(2026121001).writeAsBytes([1]);
    verifyResult = false;
    final c = make();
    await c.checkOnStart();
    expect(apk(2026121001).existsSync(), isFalse);
    expect(c.state, isA<Available>());
  });

  test('startUpdate downloads and ends ReadyToInstall', () async {
    final c = make();
    await c.checkOnStart();
    final seen = <UpdateState>[];
    c.addListener(() => seen.add(c.state));
    expect(await c.startUpdate(), isNull);
    expect(seen.any((s) => s is Downloading), isTrue);
    expect(c.state, isA<ReadyToInstall>());
    expect(apk(2026121001).existsSync(), isTrue);
  });

  test('download completion never opens installer by itself', () async {
    final c = make();
    await c.checkOnStart();
    await c.startUpdate();
    expect(platform.installCalls, isEmpty);
    expect(await c.install(), isNull);
    expect(platform.installCalls, hasLength(1));
  });

  test('startUpdate refused while uploads are pending', () async {
    final c = make();
    await c.checkOnStart();
    pending.value = 2;
    expect(c.blockedByUploads, isTrue);
    expect(await c.startUpdate(), UpdateRefusal.uploadsPending);
    expect(c.state, isA<Available>());
    expect(downloads, 0);
  });

  test('blockedByUploads notifies when pending changes', () async {
    final c = make();
    var n = 0;
    c.addListener(() => n++);
    pending.value = 1;
    pending.value = 0;
    expect(n, 2);
  });

  test('denied permission returns to available without download', () async {
    platform
      ..canInstallNow = false
      ..grants = false;
    final c = make();
    await c.checkOnStart();
    expect(await c.startUpdate(), UpdateRefusal.permissionDenied);
    expect(platform.permissionRequests, 1);
    expect(c.state, isA<Available>());
    expect(downloads, 0);
  });

  test('granted permission proceeds to download', () async {
    platform
      ..canInstallNow = false
      ..grants = true;
    final c = make();
    await c.checkOnStart();
    expect(await c.startUpdate(), isNull);
    expect(c.state, isA<ReadyToInstall>());
  });

  test('cancel deletes partial file and returns to available', () async {
    onDownload = (to, onProgress, cancel) async {
      final part = File('${to.path}.part');
      await part.writeAsBytes([1]);
      onProgress(1, 10);
      final done = Completer<void>();
      unawaited(cancel.whenCancel.then((_) async {
        await part.delete();
        done.completeError(DioException.requestCancelled(
            requestOptions: RequestOptions(), reason: 'cancelado'));
      }));
      return done.future;
    };
    final c = make();
    await c.checkOnStart();
    final f = c.startUpdate();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(c.state, isA<Downloading>());
    c.cancelDownload();
    expect(await f, isNull);
    expect(c.state, isA<Available>());
    expect(dir.listSync(), isEmpty);
  });

  test('download error returns to available and rethrows', () async {
    onDownload = (to, p, cancel) async => throw StateError('rede');
    final c = make();
    await c.checkOnStart();
    await expectLater(c.startUpdate(), throwsStateError);
    expect(c.state, isA<Available>());
  });

  test('checksum mismatch deletes file and throws ApkCorrupted', () async {
    verifyResult = false;
    final c = make();
    await c.checkOnStart();
    await expectLater(c.startUpdate(), throwsA(isA<ApkCorrupted>()));
    expect(c.state, isA<Available>());
    expect(apk(2026121001).existsSync(), isFalse);
  });

  test('install is refused while uploads are pending', () async {
    final c = make();
    await c.checkOnStart();
    await c.startUpdate();
    pending.value = 1;
    expect(await c.install(), UpdateRefusal.uploadsPending);
    expect(platform.installCalls, isEmpty);
  });

  test('install does nothing outside ReadyToInstall', () async {
    final c = make();
    await c.checkOnStart();
    expect(await c.install(), isNull);
    expect(platform.installCalls, isEmpty);
  });

  test('dismiss hides and a manual check with news resets it', () async {
    final c = make();
    await c.checkOnStart();
    c.dismiss();
    expect(c.dismissed, isTrue);
    expect(await c.checkManually(), isNotNull);
    expect(c.dismissed, isFalse);
  });

  test('manual check throws and reports up to date', () async {
    final c = make();
    fetchError = const UpdateCheckFailed('x');
    await expectLater(c.checkManually(), throwsA(isA<UpdateCheckFailed>()));
    fetchError = null;
    latest = release(2026120301);
    expect(await c.checkManually(), isNull);
    expect(c.state, isA<UpToDate>());
  });
}
