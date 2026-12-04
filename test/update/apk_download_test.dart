import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flycomm/update/apk_download.dart';

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions) handler;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
          Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('apk_dl'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Dio dioWith(Future<ResponseBody> Function(RequestOptions) h) =>
      Dio()..httpClientAdapter = _FakeAdapter(h);

  final url = Uri.parse('https://example.invalid/app.apk');

  test('download writes file and reports progress', () async {
    final bytes = Uint8List.fromList(List.generate(5000, (i) => i % 251));
    final dio = dioWith((_) async => ResponseBody.fromBytes(bytes, 200,
        headers: {
          Headers.contentLengthHeader: ['${bytes.length}'],
        }));
    final to = File('${tmp.path}/a.apk');
    var lastReceived = -1;
    var lastTotal = -1;
    await downloadApk(
      dio: dio,
      url: url,
      to: to,
      onProgress: (r, t) {
        lastReceived = r;
        lastTotal = t;
      },
      cancel: CancelToken(),
    );
    expect(to.readAsBytesSync(), bytes);
    expect(File('${to.path}.part').existsSync(), isFalse);
    expect(lastReceived, lastTotal);
    expect(lastReceived, bytes.length);
  });

  test('failed download leaves no file', () async {
    Stream<Uint8List> broken() async* {
      yield Uint8List(100);
      throw const SocketException('caiu');
    }

    final dio = dioWith((_) async => ResponseBody(broken(), 200, headers: {
          Headers.contentLengthHeader: ['1000'],
        }));
    final to = File('${tmp.path}/a.apk');
    await expectLater(
      downloadApk(
        dio: dio,
        url: url,
        to: to,
        onProgress: (_, __) {},
        cancel: CancelToken(),
      ),
      throwsA(anything),
    );
    expect(to.existsSync(), isFalse);
    expect(File('${to.path}.part').existsSync(), isFalse);
  });

  test('sha256Matches true/false', () async {
    final f = File('${tmp.path}/abc')..writeAsStringSync('abc');
    const hex =
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
    expect(await sha256Matches(f, hex), isTrue);
    expect(await sha256Matches(f, hex.toUpperCase()), isTrue);
    expect(await sha256Matches(f, '0' * 64), isFalse);
  });
}
