import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:modlinq/packs/pack_source.dart';
import 'package:path/path.dart' as p;

const _tagUrl = 'https://api.github.com/repos/hugobugomugo/Modlinq/releases/tags/v9.9.9';
const _zip = 'modlinq-9.9.9-pack-sp.zip';
final _sum = 'a' * 64;
final _otherSum = 'b' * 64;

String _release({required String body, required bool withPack, bool withSums = false}) =>
    jsonEncode({
      'tag_name': 'v9.9.9',
      'body': body,
      'assets': [
        {'name': 'modlinq-9.9.9-linux-x64.zip', 'browser_download_url': 'https://dl/app.zip'},
        if (withPack) {'name': _zip, 'browser_download_url': 'https://dl/sp.zip'},
        if (withSums) {'name': 'SHA256SUMS.txt', 'browser_download_url': 'https://dl/sums'},
      ],
    });

void main() {
  group('remote', () {
    test('picks the asset url and the sum from the body', () async {
      final seen = <http.BaseRequest>[];
      final client = MockClient((request) async {
        seen.add(request);
        return http.Response(_release(body: '$_sum  $_zip\n', withPack: true), 200);
      });

      final source = await PackSource.remote(client, 'sp', '9.9.9');

      expect(source.url, 'https://dl/sp.zip');
      expect(source.localZip, isNull);
      expect(source.fileName, _zip);
      expect(source.expectedSha256, _sum);
      expect(seen.single.url.toString(), _tagUrl);
      expect(seen.single.headers['Accept'], 'application/vnd.github+json');
      expect(seen.single.headers['User-Agent'], 'modlinq-packs');
    });

    test('falls back to the SHA256SUMS.txt asset', () async {
      final client = MockClient((request) async {
        if (request.url.toString() == 'https://dl/sums') {
          return http.Response('$_otherSum  $_zip\n', 200);
        }
        return http.Response(
          _release(body: 'no sums here', withPack: true, withSums: true),
          200,
        );
      });

      final source = await PackSource.remote(client, 'sp', '9.9.9');

      expect(source.expectedSha256, _otherSum);
    });

    test('a missing release is an HttpException', () async {
      final client = MockClient((_) async => http.Response('nope', 404));

      expect(PackSource.remote(client, 'sp', '9.9.9'), throwsA(isA<HttpException>()));
    });

    test('a release without the pack is a StateError', () async {
      final client = MockClient(
        (_) async => http.Response(_release(body: '$_sum  $_zip', withPack: false), 200),
      );

      expect(PackSource.remote(client, 'sp', '9.9.9'), throwsStateError);
    });

    test('a release without any sum is refused', () async {
      final client = MockClient(
        (_) async => http.Response(_release(body: 'none', withPack: true), 200),
      );

      expect(PackSource.remote(client, 'sp', '9.9.9'), throwsStateError);
    });
  });

  group('local', () {
    late Directory tmp;

    setUp(() => tmp = Directory.systemTemp.createTempSync('pack_source_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('absent zip gives null', () {
      expect(PackSource.local(tmp.path, 'sp', '9.9.9'), isNull);
    });

    test('present zip with its sum is used', () {
      File(p.join(tmp.path, 'packs', _zip))
        ..createSync(recursive: true)
        ..writeAsStringSync('zip');
      File(p.join(tmp.path, 'packs', 'SHA256SUMS.txt')).writeAsStringSync('$_sum  $_zip\n');

      final source = PackSource.local(tmp.path, 'sp', '9.9.9')!;

      expect(source.localZip, p.join(tmp.path, 'packs', _zip));
      expect(source.url, isNull);
      expect(source.expectedSha256, _sum);
    });

    test('zip without its line is refused', () {
      File(p.join(tmp.path, 'packs', _zip))
        ..createSync(recursive: true)
        ..writeAsStringSync('zip');
      File(p.join(tmp.path, 'packs', 'SHA256SUMS.txt'))
          .writeAsStringSync('$_sum  modlinq-9.9.9-pack-nte.zip\n');

      expect(() => PackSource.local(tmp.path, 'sp', '9.9.9'), throwsStateError);
    });

    test('zip without any sums file is refused', () {
      File(p.join(tmp.path, 'packs', _zip))
        ..createSync(recursive: true)
        ..writeAsStringSync('zip');

      expect(() => PackSource.local(tmp.path, 'sp', '9.9.9'), throwsStateError);
    });
  });
}
