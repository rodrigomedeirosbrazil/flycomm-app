import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flycomm/ui/update_banner.dart';
import 'package:flycomm/update/github_release.dart';
import 'package:flycomm/update/update_controller.dart';
import 'package:flycomm/update/update_platform.dart';

class _Platform implements UpdatePlatform {
  @override
  Future<InstalledVersion> installedVersion() async => const InstalledVersion(
      versionCode: 2026120301, versionName: '2026-12-03.1');

  @override
  Future<bool> canInstall() async => true;

  @override
  Future<bool> requestInstallPermission() async => true;

  @override
  Future<void> install(File apk) async {}
}

final _release = AvailableRelease(
  tag: '2026-12-10.1',
  versionCode: 2026121001,
  apkUrl: Uri.parse('https://example.test/a.apk'),
  sizeBytes: 52 * 1024 * 1024,
  sha256: 'a' * 64,
);

void main() {
  late Directory dir;
  late UpdateController controller;

  Future<void> pumpBanner(WidgetTester tester) => tester.pumpWidget(
      MaterialApp(home: Scaffold(body: UpdateBanner(controller: controller))));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('banner_test');
    controller = UpdateController(
      fetchLatest: () async => _release,
      platform: _Platform(),
      pendingUploads: ValueNotifier<int>(0),
      updatesDir: dir,
      download: ({required url, required to, required onProgress, required cancel}) async {
        to.writeAsBytesSync([1, 2, 3]);
      },
      verify: (_, __) async => true,
    );
  });

  tearDown(() {
    controller.dispose();
    dir.deleteSync(recursive: true);
  });

  testWidgets('hidden when up to date', (tester) async {
    await pumpBanner(tester);
    expect(find.textContaining('Versão nova'), findsNothing);
    expect(find.text('Atualizar'), findsNothing);
  });

  testWidgets('shows version, installed version and size when available',
      (tester) async {
    await tester.runAsync(controller.checkOnStart);
    await pumpBanner(tester);
    expect(find.text('Versão nova disponível: 2026-12-10.1'), findsOneWidget);
    expect(find.textContaining('Você está na 2026-12-03.1'), findsOneWidget);
    expect(find.textContaining('52'), findsOneWidget);
    expect(find.text('Atualizar'), findsOneWidget);
    expect(find.text('Agora não'), findsOneWidget);
  });

  testWidgets('Agora não hides banner', (tester) async {
    await tester.runAsync(controller.checkOnStart);
    await pumpBanner(tester);
    await tester.tap(find.text('Agora não'));
    await tester.pump();
    expect(find.text('Atualizar'), findsNothing);
    expect(controller.dismissed, isTrue);
  });

  testWidgets('ReadyToInstall shows Instalar', (tester) async {
    await tester.runAsync(() async {
      await controller.checkOnStart();
      await controller.startUpdate();
    });
    await pumpBanner(tester);
    expect(find.text('Baixada.'), findsOneWidget);
    expect(find.text('Instalar'), findsOneWidget);
  });
}
