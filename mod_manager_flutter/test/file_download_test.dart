import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/services/file_download.dart';
import 'package:path/path.dart' as p;

/// A stand-in for GameBanana: /dl redirects to /file, the way gamebanana.com/dl
/// sends the client on to a filecache node.
class _Server {
  final HttpServer server;
  final Uint8List body;
  final List<String?> ranges = [];

  /// Called per /file request with its index; returns false to fall back to
  /// the plain ranged answer.
  final Future<bool> Function(HttpRequest request, int index)? custom;

  _Server(this.server, this.body, this.custom) {
    // The client hangs up on purpose mid-body; that is not a test failure.
    server.listen((request) => _handle(request).catchError((_) {}));
  }

  static Future<_Server> start(
    int size, {
    Future<bool> Function(HttpRequest request, int index)? custom,
  }) async {
    final body = Uint8List.fromList(List.generate(size, (i) => i * 7 % 251));
    return _Server(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      body,
      custom,
    );
  }

  String get url => 'http://${server.address.host}:${server.port}/dl';

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    if (request.uri.path == '/dl') {
      await response.redirect(Uri.parse('/file'), status: HttpStatus.found);
      return;
    }

    final range = request.headers.value(HttpHeaders.rangeHeader);
    ranges.add(range);
    if (custom != null && await custom!(request, ranges.length - 1)) return;

    final match = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(range ?? '')!;
    final start = int.parse(match[1]!);
    final end = match[2]!.isEmpty ? body.length - 1 : int.parse(match[2]!);
    response
      ..statusCode = HttpStatus.partialContent
      ..headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${body.length}',
      )
      ..add(body.sublist(start, end + 1));
    await response.close();
  }
}

/// Answers like raw.githubusercontent.com does for text: gzip when the client
/// takes it, with a range that counts the compressed bytes.
Future<bool> _gzipLikeGitHub(HttpRequest request, int index) async {
  final accepts = request.headers.value(HttpHeaders.acceptEncodingHeader) ?? '';
  if (!accepts.contains('gzip')) return false;
  final packed = gzip.encode(List.generate(1061, (i) => i * 7 % 251));
  request.response
    ..statusCode = HttpStatus.partialContent
    ..headers.set(HttpHeaders.contentEncodingHeader, 'gzip')
    ..headers.set(
      HttpHeaders.contentRangeHeader,
      'bytes 0-${packed.length - 1}/${packed.length}',
    )
    ..add(packed);
  await request.response.close();
  return true;
}

void main() {
  test('a file uses eight connections from 2 MB up', () {
    expect(downloadSegments, 8);
    expect(minSegmentedSize, 2 * 1024 * 1024);
  });

  late Directory dir;
  late String target;
  final servers = <_Server>[];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('file_download_test');
    target = p.join(dir.path, 'mod.zip');
  });

  tearDown(() async {
    for (final s in servers) {
      await s.server.close(force: true);
    }
    servers.clear();
    dir.deleteSync(recursive: true);
  });

  Future<_Server> serve(
    int size, {
    Future<bool> Function(HttpRequest request, int index)? custom,
  }) async {
    final s = await _Server.start(size, custom: custom);
    servers.add(s);
    return s;
  }

  test('a large file comes in as four ranges after the redirect', () async {
    final server = await serve(100000);
    final progress = <double>[];

    await downloadFile(server.url, target, progress.add, minSegmented: 1024, segments: 4);

    expect(File(target).readAsBytesSync(), server.body);
    expect(server.ranges.first, 'bytes=0-');
    expect(
      server.ranges.skip(1),
      unorderedEquals([
        'bytes=25000-49999',
        'bytes=50000-74999',
        'bytes=75000-99999',
      ]),
    );
    expect(progress.last, 1.0);
  });

  test('maxBytes stops a ranged download whose total is too big', () async {
    final server = await serve(4096);

    await expectLater(
      downloadFile(server.url, target, (_) {}, maxBytes: 1024),
      throwsA(isA<HttpException>()),
    );
    expect(server.ranges, ['bytes=0-']);
    expect(File(target).existsSync(), isFalse);
  });

  test('a small file takes one connection', () async {
    final server = await serve(5000);

    await downloadFile(server.url, target, (_) {}, minSegmented: 1024 * 1024);

    expect(File(target).readAsBytesSync(), server.body);
    expect(server.ranges, ['bytes=0-']);
  });

  test('a file the server would send compressed arrives unchanged', () async {
    final server = await serve(1061, custom: _gzipLikeGitHub);
    for (final url in [server.url, server.url.replaceFirst('/dl', '/file')]) {
      await downloadFile(url, target, (_) {});
      expect(File(target).readAsBytesSync(), server.body, reason: url);
      File(target).deleteSync();
    }
  });

  test('a server without ranges sends the whole file once', () async {
    late _Server server;
    server = await serve(
      50000,
      custom: (request, _) async {
        request.response.add(server.body);
        await request.response.close();
        return true;
      },
    );

    await downloadFile(server.url, target, (_) {}, minSegmented: 1024);

    expect(File(target).readAsBytesSync(), server.body);
    expect(server.ranges, hasLength(1));
  });

  test(
    'a part cut off midway is asked for again from where it stopped',
    () async {
      late _Server server;
      server = await serve(
        100000,
        custom: (request, index) async {
          // The part from 25000 sends 1000 of its 25000 bytes and hangs up.
          if (request.headers.value(HttpHeaders.rangeHeader) !=
              'bytes=25000-49999') {
            return false;
          }
          request.response
            ..statusCode = HttpStatus.partialContent
            ..headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes 25000-49999/100000',
            )
            ..add(server.body.sublist(25000, 26000));
          await request.response.close();
          return true;
        },
      );

      await downloadFile(server.url, target, (_) {}, minSegmented: 1024, segments: 4);

      expect(File(target).readAsBytesSync(), server.body);
      expect(server.ranges, contains('bytes=26000-49999'));
    },
  );

  test(
    'a part answered with the whole file fails instead of corrupting it',
    () async {
      late _Server server;
      server = await serve(
        100000,
        custom: (request, index) async {
          if (index == 0) return false;
          request.response.add(server.body);
          await request.response.close();
          return true;
        },
      );

      await expectLater(
        downloadFile(server.url, target, (_) {}, minSegmented: 1024),
        throwsA(isA<HttpException>()),
      );
    },
  );

  test('an abort during a stall ends the download at once and leaves no file', () async {
    final hold = Completer<void>();
    addTearDown(() {
      if (!hold.isCompleted) hold.complete();
    });
    final server = await serve(
      100000,
      custom: (request, _) async {
        request.response
          ..statusCode = HttpStatus.partialContent
          ..headers.set(HttpHeaders.contentRangeHeader, 'bytes 0-99999/100000')
          ..add(List.filled(1000, 1));
        await request.response.flush();
        await hold.future;
        return true;
      },
    );
    final abort = Completer<void>();
    final clock = Stopwatch()..start();
    final _ = Future<void>.delayed(const Duration(milliseconds: 300), abort.complete);

    await expectLater(
      downloadFile(server.url, target, (_) {}, minSegmented: 1024 * 1024, abort: abort.future),
      throwsA(anything),
    );

    expect(clock.elapsed, lessThan(const Duration(milliseconds: 1500)));
    expect(File(target).existsSync(), isFalse);
  });

  test('a missing file is an error', () async {
    final server = await serve(
      10,
      custom: (request, _) async {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return true;
      },
    );

    await expectLater(
      downloadFile(server.url, target, (_) {}),
      throwsA(
        isA<HttpException>().having(
          (e) => e.message,
          'message',
          contains('404'),
        ),
      ),
    );
  });
}
