import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flycomm/update/github_release.dart';

Map<String, dynamic> fixture() => jsonDecode(
        File('test/update/fixtures/latest_release.json').readAsStringSync())
    as Map<String, dynamic>;

Map<String, dynamic> firstAsset(Map<String, dynamic> json) =>
    (json['assets'] as List).first as Map<String, dynamic>;

void main() {
  test('real fixture parses', () {
    final r = parseLatestRelease(fixture())!;
    expect(r.tag, '2026-12-03.1');
    expect(r.versionCode, 2026120301);
    expect(
      r.apkUrl.toString(),
      'https://github.com/rodrigomedeirosbrazil/flycomm-app/releases/download/2026-12-03.1/flycomm-2026-12-03.1.apk',
    );
    expect(r.sizeBytes, 61575250);
    expect(r.sha256,
        '92e9eb35b0a6f3b5f9e4a8f98e851ea5719414aacc45f4a2bfd1766a171d6c25');
  });

  test('no apk asset -> null', () {
    final j = fixture()..['assets'] = <dynamic>[];
    expect(parseLatestRelease(j), isNull);
  });

  test('two apk assets -> null', () {
    final j = fixture();
    j['assets'] = [firstAsset(j), Map<String, dynamic>.of(firstAsset(j))];
    expect(parseLatestRelease(j), isNull);
  });

  test('missing digest -> null', () {
    final j = fixture();
    firstAsset(j).remove('digest');
    expect(parseLatestRelease(j), isNull);
  });

  test('digest not sha256 -> null', () {
    final j = fixture();
    firstAsset(j)['digest'] = 'md5:d41d8cd98f00b204e9800998ecf8427e';
    expect(parseLatestRelease(j), isNull);
  });

  test('bad tag -> null', () {
    final j = fixture()..['tag_name'] = 'v1.2.3';
    expect(parseLatestRelease(j), isNull);
  });
}
