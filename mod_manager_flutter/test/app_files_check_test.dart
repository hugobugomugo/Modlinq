import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:modlinq/integrity/app_file_list.dart';
import 'package:modlinq/integrity/app_files_check.dart';
import 'package:modlinq/packs/pack_installer.dart';
import 'package:modlinq/packs/pack_store.dart';
import 'package:path/path.dart' as p;

const _listName = 'modlinq-9.9.9-linux-x64-files.json';

/// Real connections, sent to a loopback [port] whatever host was asked for.
class _Rerouted extends http.BaseClient {
  final int port;
  final http.Client _inner = http.Client();

  _Rerouted(this.port);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final url = request.url.replace(
      scheme: 'http',
      host: InternetAddress.loopbackIPv4.address,
      port: port,
    );
    return _inner.send(
      http.Request(request.method, url)..headers.addAll(request.headers),
    );
  }

  @override
  void close() => _inner.close();
}

/// Scope A of "Check files": the app's own files against the list its
/// release was built with, plus the installed game packs.
void main() {
  late Directory tmp;
  late String install;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('app_files_');
    install = p.join(tmp.path, 'install');
    for (final path in [
      'modlinq',
      'lib/libapp.so',
      'data/flutter_assets/assets/icon.png',
    ]) {
      File(p.join(install, path))
        ..createSync(recursive: true)
        ..writeAsStringSync('content of $path');
    }
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  File installed(String path) => File(p.join(install, path));

  AppFileList listOf(String dir, {String version = '9.9.9'}) =>
      buildFileListSync(dir, version, 'linux-x64');

  Future<({AppFileList? list, String? notChecked})> load(http.Client client) =>
      loadAppFileList(
        installDir: install,
        version: '9.9.9',
        platform: 'linux-x64',
        client: client,
      );

  /// A release that ships [list], summed as [sum] in its body.
  MockClient release(String list, {String? sum, bool withList = true}) =>
      MockClient((request) async {
        if (request.url.toString() == 'https://dl/list') {
          return http.Response(list, 200);
        }
        expect(request.url.path, endsWith('/releases/tags/v9.9.9'));
        return http.Response(
          jsonEncode({
            'body': '${sum ?? sha256.convert(utf8.encode(list))}  $_listName\n',
            'assets': [
              if (withList)
                {'name': _listName, 'browser_download_url': 'https://dl/list'},
            ],
          }),
          200,
        );
      });

  group('where the list comes from', () {
    test('a local build never asks the release', () async {
      final asked = <Uri>[];
      final client = MockClient((request) async {
        asked.add(request.url);
        return http.Response('', 404);
      });
      Directory(p.join(install, 'packs')).createSync();

      final none = await load(client);
      expect(none.list, isNull);
      expect(none.notChecked, 'this build ships no file list');

      File(
        p.join(install, 'packs', _listName),
      ).writeAsStringSync(listOf(install).encode());
      final own = await load(client);
      expect(own.list?.files, hasLength(3));
      expect(isLocalBuild(install), isTrue);
      expect(own.notChecked, isNull);
      expect(asked, isEmpty);
    });

    test('a release install takes the list of its own version', () async {
      final result = await load(release(listOf(install).encode()));

      expect(result.list?.files, hasLength(3));
      expect(isLocalBuild(install), isFalse);
      expect(result.notChecked, isNull);
    });

    test('a compressed answer still gives the whole list', () async {
      final list = listOf(install).encode();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final asked = <String, String?>{};
      server.listen((request) async {
        asked[request.uri.path] = request.headers.value('range');
        final body = request.uri.path == '/list'
            ? list
            : jsonEncode({
                'body': '${sha256.convert(utf8.encode(list))}  $_listName\n',
                'assets': [
                  {
                    'name': _listName,
                    'browser_download_url': 'https://dl/list',
                  },
                ],
              });
        request.response.headers
          ..set('content-type', 'application/json; charset=utf-8')
          ..set('content-encoding', 'gzip');
        request.response.add(gzip.encode(utf8.encode(body)));
        await request.response.close();
      });

      final result = await load(_Rerouted(server.port));

      expect(result.notChecked, isNull);
      expect(result.list?.files, hasLength(3));
      expect(asked, hasLength(2));
      expect(asked.values.nonNulls, isEmpty, reason: 'no ranged request');
    });

    test('a list that cannot be trusted is not used', () async {
      final good = listOf(install).encode();
      final cases = {
        'the file list failed its sha256': release(good, sum: 'a' * 64),
        'release v9.9.9 has no file list': release(good, withList: false),
        'the file list is for 9.9.8 linux-x64': release(
          listOf(install, version: '9.9.8').encode(),
        ),
        'no release v9.9.9: 404': MockClient(
          (_) async => http.Response('nope', 404),
        ),
        'needs network': MockClient(
          (_) async => throw http.ClientException('x'),
        ),
      };

      for (final entry in cases.entries) {
        final result = await load(entry.value);
        expect(result.list, isNull, reason: entry.key);
        expect(result.notChecked, entry.key);
      }
    });
  });

  group('files', () {
    test('an untouched install has no findings', () async {
      expect(await checkAppFiles(install, listOf(install)), isEmpty);
    });

    test('changed, missing and leftover files are named', () async {
      final list = listOf(install);
      installed('lib/libapp.so').writeAsStringSync('Content of lib/libapp.so');
      installed('modlinq').deleteSync();
      installed('data/flutter_assets/assets/characters_nte/x.png')
        ..createSync(recursive: true)
        ..writeAsStringSync('old');

      final findings = await checkAppFiles(install, list);

      expect(findings.map((f) => f.text), [
        'lib/libapp.so was changed',
        'modlinq is missing',
        'data/flutter_assets/assets/characters_nte/x.png is left over from an older version',
      ]);
    });

    test('a file that cannot be read counts as changed', () async {
      final list = listOf(install);
      final locked = installed('lib/libapp.so').path;
      expect(Process.runSync('chmod', ['000', locked]).exitCode, 0);

      final findings = await checkAppFiles(install, list);

      expect(findings.single.text, 'lib/libapp.so was changed');
    }, skip: Platform.isWindows);

    test('files the installer or the portable zip add are ignored', () async {
      final list = listOf(install);
      for (final name in [
        'README.txt',
        'unins000.exe',
        'selected-games.txt',
        'packs/x.zip',
      ]) {
        installed(name)
          ..createSync(recursive: true)
          ..writeAsStringSync('extra');
      }

      expect(await checkAppFiles(install, list), isEmpty);
    });

    test('progress ends at 1 and a cancel stops the check', () async {
      final list = listOf(install);
      final port = ReceivePort();
      final seen = <double>[];
      final listener = port.listen((m) {
        if (m is double) seen.add(m);
      });
      expect(
        await checkAppFiles(install, list, toMain: port.sendPort),
        isEmpty,
      );
      await Future<void>.delayed(Duration.zero);
      expect(seen.last, 1.0);
      await listener.cancel();

      final cancel = PackCancel()..cancel();
      final cancelPort = ReceivePort();
      final cancelListener = cancelPort.listen((m) {
        if (m is SendPort) cancel.bindIsolate(m);
      });
      await expectLater(
        checkAppFiles(install, list, toMain: cancelPort.sendPort),
        throwsStateError,
      );
      await cancelListener.cancel();
    });
  });

  test('packs that need something are listed, good ones are not', () {
    final findings = packFindings(const {
      'nte': PackStatus(PackState.damaged, 'changed nte_loader/loader.asi'),
      'sp': PackStatus(PackState.missing),
      'zzz': PackStatus(PackState.outdated, 'pack 2.1.9'),
      'ww': PackStatus(PackState.ok),
    });

    expect(findings.map((f) => '${f.gameKey} ${f.text}'), [
      'nte Game files are damaged: changed nte_loader/loader.asi',
      'sp Game files are missing',
      'zzz Game files are outdated (pack 2.1.9), an update is pending',
    ]);
  });
}
