import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/services/verified_download.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;
  late String target;
  HttpServer? server;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('verified_download_test');
    target = p.join(dir.path, 'Everlight.asi');
  });

  tearDown(() async {
    await server?.close(force: true);
    server = null;
    dir.deleteSync(recursive: true);
  });

  /// Answers every request with [status] and [body], announcing the length
  /// only when [announce] is set.
  Future<String> serve(
    List<int> body, {
    int status = 200,
    bool announce = true,
  }) async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server = s;
    s.listen((request) async {
      final response = request.response..statusCode = status;
      if (announce) response.contentLength = body.length;
      response.add(body);
      await response.close();
    });
    return 'http://127.0.0.1:${s.port}/f';
  }

  String hashOf(List<int> bytes) => crypto.sha256.convert(bytes).toString();

  void expectNothingLeft() {
    expect(File(target).existsSync(), isFalse);
    expect(File('$target.part').existsSync(), isFalse);
  }

  test('matching hash lands at target, no .part left', () async {
    final body = utf8.encode('hello everlight');
    final url = await serve(body);

    await downloadVerified(
      url: url,
      target: target,
      sha256: hashOf(body),
      maxBytes: 1024,
    );

    expect(File(target).readAsBytesSync(), body);
    expect(File('$target.part').existsSync(), isFalse);
  });

  test('wrong hash leaves neither target nor .part', () async {
    final url = await serve(utf8.encode('hello'));

    await expectLater(
      downloadVerified(
        url: url,
        target: target,
        sha256: hashOf(utf8.encode('other')),
        maxBytes: 1024,
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'checksum mismatch: Everlight.asi',
        ),
      ),
    );
    expectNothingLeft();
  });

  test('body over the cap is refused, nothing left', () async {
    final body = List.filled(2048, 7);
    final url = await serve(body);

    await expectLater(
      downloadVerified(
        url: url,
        target: target,
        sha256: hashOf(body),
        maxBytes: 1024,
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'Everlight.asi is larger than 1024 bytes',
        ),
      ),
    );
    expectNothingLeft();
  });

  test('chunked body over the cap is cut off, nothing left', () async {
    final body = List.filled(2048, 7);
    final url = await serve(body, announce: false);

    await expectLater(
      downloadVerified(
        url: url,
        target: target,
        sha256: hashOf(body),
        maxBytes: 1024,
      ),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'Everlight.asi is larger than 1024 bytes',
        ),
      ),
    );
    expectNothingLeft();
  });

  test('404 leaves nothing', () async {
    final url = await serve(utf8.encode('nope'), status: 404);

    await expectLater(
      downloadVerified(
        url: url,
        target: target,
        sha256: hashOf(utf8.encode('nope')),
        maxBytes: 1024,
      ),
      throwsA(
        isA<StateError>().having((e) => e.message, 'message', contains('404')),
      ),
    );
    expectNothingLeft();
  });

  test('remote http and branch-less junk are refused', () {
    final h = hashOf(utf8.encode('x'));
    const u = 'http://127.0.0.1:1/x';
    expect(
      () => downloadVerified(
        url: 'http://example.com/x',
        target: target,
        sha256: h,
        maxBytes: 1,
      ),
      throwsArgumentError,
    );
    for (final bad in [
      'http://127.0.0.1:80@evil.com/x',
      'https://user@raw.githubusercontent.com/x',
    ]) {
      expect(
        () =>
            downloadVerified(url: bad, target: target, sha256: h, maxBytes: 1),
        throwsArgumentError,
      );
    }
    expect(
      () =>
          downloadVerified(url: u, target: target, sha256: 'abc', maxBytes: 1),
      throwsArgumentError,
    );
    expect(
      () => downloadVerified(url: u, target: target, sha256: h, maxBytes: 0),
      throwsArgumentError,
    );
    expect(
      () => downloadVerified(
        url: u,
        target: p.join(dir.path, 'missing', 'x'),
        sha256: h,
        maxBytes: 1,
      ),
      throwsArgumentError,
    );
  });

  test('an existing target is refused and kept', () async {
    File(target).writeAsStringSync('mine');
    final h = hashOf(utf8.encode('x'));

    await expectLater(
      downloadVerified(
        url: 'http://127.0.0.1:1/x',
        target: target,
        sha256: h,
        maxBytes: 1,
      ),
      throwsArgumentError,
    );
    expect(File(target).readAsStringSync(), 'mine');
  });
}
