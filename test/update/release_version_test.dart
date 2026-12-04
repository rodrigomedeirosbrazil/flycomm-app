import 'package:flutter_test/flutter_test.dart';
import 'package:flycomm/update/release_version.dart';

void main() {
  test('tag AAAA-MM-DD.N vira versionCode AAAAMMDDNN', () {
    expect(versionCodeFromTag('2026-12-03.1'), 2026120301);
    expect(versionCodeFromTag('2026-09-15.6'), 2026091506);
    expect(versionCodeFromTag('2026-12-03.42'), 2026120342);
  });

  test('formatos inesperados viram null', () {
    expect(versionCodeFromTag('2026-12-03.100'), isNull);
    expect(versionCodeFromTag('v1.2.3'), isNull);
    expect(versionCodeFromTag('2026-12-03'), isNull);
  });
}
