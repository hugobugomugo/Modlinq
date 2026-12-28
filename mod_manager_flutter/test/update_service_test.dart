import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/core/app_version.dart';
import 'package:modlinq/models/update_info.dart';
import 'package:modlinq/services/update_service.dart';

void main() {
  group('version parsing', () {
    test('strips the v prefix and pads missing parts', () {
      final (a, aPre) = UpdateService.parseVersion('v2.1');
      expect(a, [2, 1, 0]);
      expect(aPre, '');

      final (b, bPre) = UpdateService.parseVersion('2.1.3');
      expect(b, [2, 1, 3]);
      expect(bPre, '');

      final (c, cPre) = UpdateService.parseVersion('v3.0.0-beta.2');
      expect(c, [3, 0, 0]);
      expect(cPre, 'beta.2');
    });
  });

  group('isNewer', () {
    test('compares core numbers', () {
      expect(UpdateService.isNewer('2.0.1', '2.0.0'), isTrue);
      expect(UpdateService.isNewer('2.1.0', '2.0.9'), isTrue);
      expect(UpdateService.isNewer('3.0.0', '2.9.9'), isTrue);
      expect(UpdateService.isNewer('2.0.0', '2.0.0'), isFalse);
      expect(UpdateService.isNewer('1.9.9', '2.0.0'), isFalse);
    });

    test('does not trip over the v prefix', () {
      expect(UpdateService.isNewer('v2.1.0', '2.0.0'), isTrue);
      expect(UpdateService.isNewer('v2.0.0', '2.0.0'), isFalse);
    });

    test('10 sorts above 9, not below it', () {
      expect(UpdateService.isNewer('2.10.0', '2.9.0'), isTrue);
      expect(UpdateService.isNewer('2.9.0', '2.10.0'), isFalse);
    });

    test('a release beats its own prerelease', () {
      expect(UpdateService.isNewer('2.1.0', '2.1.0-beta.1'), isTrue);
      expect(UpdateService.isNewer('2.1.0-beta.1', '2.1.0'), isFalse);
      expect(UpdateService.isNewer('2.1.0-beta.2', '2.1.0-beta.1'), isTrue);
    });

    test('prerelease counters compare as numbers, not strings', () {
      expect(UpdateService.isNewer('2.1.0-dev.10', '2.1.0-dev.9'), isTrue);
      expect(UpdateService.isNewer('2.1.0-dev.9', '2.1.0-dev.10'), isFalse);
      expect(UpdateService.isNewer('2.1.0-dev.100', '2.1.0-dev.99'), isTrue);
      expect(UpdateService.isNewer('2.1.0-dev.2', '2.1.0-dev.2'), isFalse);
    });

    test('numeric identifiers rank below alphanumeric ones', () {
      expect(UpdateService.isNewer('2.1.0-beta', '2.1.0-1'), isTrue);
      expect(UpdateService.isNewer('2.1.0-1', '2.1.0-beta'), isFalse);
    });

    test('a longer tail outranks a shorter identical prefix', () {
      expect(UpdateService.isNewer('2.1.0-dev.1.1', '2.1.0-dev.1'), isTrue);
      expect(UpdateService.isNewer('2.1.0-dev.1', '2.1.0-dev.1.1'), isFalse);
    });

    test('a stable release still beats any dev build of the same core', () {
      expect(UpdateService.isNewer('2.1.0', '2.1.0-dev.99'), isTrue);
      expect(UpdateService.isNewer('2.1.0-dev.99', '2.1.0'), isFalse);
    });
  });

  group('checksum file', () {
    test('parses sha256sum output', () {
      const body = '''
9f2fcd0dbd2e6f0f4b0e1f7a7c2f3e4d5a6b7c8d9e0f1a2b3c4d5e6f7a8b9c0d  modlinq-2.1.0-linux-x64.zip
1111111111111111111111111111111111111111111111111111111111111111 *modlinq-2.1.0-windows-x64.zip
''';
      final map = UpdateService.parseChecksums(body);
      expect(map['modlinq-2.1.0-linux-x64.zip'],
          '9f2fcd0dbd2e6f0f4b0e1f7a7c2f3e4d5a6b7c8d9e0f1a2b3c4d5e6f7a8b9c0d');
      expect(map['modlinq-2.1.0-windows-x64.zip'],
          '1111111111111111111111111111111111111111111111111111111111111111');
    });

    test('ignores junk lines', () {
      expect(UpdateService.parseChecksums('not a checksum\n\n'), isEmpty);
    });
  });

  group('install kind', () {
    test('system paths are managed', () {
      expect(UpdateService.isSystemPath('/opt/modlinq'), isTrue);
      expect(UpdateService.isSystemPath('/usr/lib/modlinq'), isTrue);
      expect(UpdateService.isSystemPath(r'C:\Program Files\Modlinq'), isTrue);
    });

    test('user owned paths are not', () {
      expect(UpdateService.isSystemPath('/home/higa/apps/modlinq'), isFalse);
      expect(UpdateService.isSystemPath(r'D:\games\modlinq'), isFalse);
    });

    test('an install with an uninstaller next to it is installed, not portable',
        () async {
      final dir = Directory.systemTemp.createTempSync('modlinq-installed');
      addTearDown(() => dir.deleteSync(recursive: true));
      File(p.join(dir.path, 'unins000.exe')).writeAsStringSync('');

      expect(
        await UpdateService.detectInstallKind(dir: dir),
        InstallKind.installed,
      );
    });

    test('the installer is verified against its own checksum line', () async {
      final zipSum = 'a' * 64;
      final exeSum = 'b' * 64;
      final info = UpdateInfo(
        version: '2.1.0',
        tag: 'v2.1.0',
        notes: '$zipSum  modlinq-2.1.0-windows-x64.zip\n'
            '$exeSum  modlinq-setup-2.1.0.exe\n',
        assetName: 'modlinq-2.1.0-windows-x64.zip',
        assetUrl: 'https://example.test/windows.zip',
        assetSize: 1,
        installerName: 'modlinq-setup-2.1.0.exe',
        installerUrl: 'https://example.test/setup.exe',
      );

      final svc = UpdateService(
        client: MockClient((_) async => http.Response('nope', 404)),
      );

      expect(
        await svc.fetchExpectedChecksum(info, fileName: info.installerName),
        exeSum,
      );
      expect(
        await svc.fetchExpectedChecksum(info),
        zipSum,
      );
    });

    test('an installed copy updates through its installer', () {
      expect(
        UpdateService.installerArgs(),
        ['/SILENT', '/CLOSEAPPLICATIONS', '/RESTARTAPPLICATIONS'],
      );
    });

    test('a writable user dir is portable', () async {
      final tmp = await Directory.systemTemp.createTemp('modlinq-kind');
      addTearDown(() => tmp.delete(recursive: true));
      expect(
        await UpdateService.detectInstallKind(dir: tmp),
        InstallKind.portable,
      );
    });

    test('a system dir is managed without touching the filesystem', () async {
      expect(
        await UpdateService.detectInstallKind(dir: Directory('/opt/modlinq')),
        InstallKind.managed,
      );
    });
  });

  group('check', () {
    Map<String, dynamic> release(String tag, {bool withInstaller = true}) => {
          'tag_name': tag,
          'body': '',
          'assets': [
            {
              'name': 'modlinq-2.1.0-linux-x64.zip',
              'browser_download_url': 'https://example.test/linux.zip',
              'size': 1,
            },
            {
              'name': 'modlinq-2.1.0-windows-x64.zip',
              'browser_download_url': 'https://example.test/windows.zip',
              'size': 1,
            },
            if (withInstaller)
              {
                'name': 'modlinq-setup-2.1.0.exe',
                'browser_download_url': 'https://example.test/setup.exe',
                'size': 1,
              },
          ],
        };

    Directory tempDir() {
      final dir = Directory.systemTemp.createTempSync('modlinq-check');
      addTearDown(() => dir.deleteSync(recursive: true));
      return dir;
    }

    test('a package managed copy is told to use its package manager', () async {
      final svc = UpdateService(
        client: MockClient((_) async => http.Response('', 500)),
      );

      final result = await svc.check(
        current: '2.0.0',
        dir: Directory('/usr/lib/modlinq'),
      );

      expect(result.availability, UpdateAvailability.unsupported);
      expect(result.kind, InstallKind.managed);
    });

    test('a newer release is reported as available', () async {
      final svc = UpdateService(
        client: MockClient(
          (_) async => http.Response(jsonEncode(release('v2.1.0')), 200),
        ),
      );

      final result = await svc.check(current: '2.0.0', dir: tempDir());

      expect(result.availability, UpdateAvailability.available);
      expect(result.info!.version, '2.1.0');
      expect(result.hasUpdate, isTrue);
    });

    test('the current version reports up to date', () async {
      final svc = UpdateService(
        client: MockClient(
          (_) async => http.Response(jsonEncode(release('v2.0.0')), 200),
        ),
      );

      final result = await svc.check(current: '2.0.0', dir: tempDir());

      expect(result.availability, UpdateAvailability.upToDate);
      expect(result.hasUpdate, isFalse);
    });

    test('a failed check says so instead of claiming to be current', () async {
      final svc = UpdateService(
        client: MockClient((_) async => http.Response('boom', 500)),
      );

      final result = await svc.check(current: '2.0.0', dir: tempDir());

      expect(result.availability, UpdateAvailability.failed);
      expect(result.error, isNotNull);
    });

    test('an installed copy needs an installer in the release', () async {
      final dir = tempDir();
      File(p.join(dir.path, UpdateService.uninstallerName)).writeAsStringSync('');

      final svc = UpdateService(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode(release('v2.1.0', withInstaller: false)),
            200,
          ),
        ),
      );

      final result = await svc.check(current: '2.0.0', dir: dir);

      expect(result.availability, UpdateAvailability.unsupported);
      expect(result.kind, InstallKind.installed);
      expect(result.error, isNotNull);
    });
  });

  group('checkForUpdate', () {
    Map<String, dynamic> release(String tag) => {
          'tag_name': tag,
          'body': 'notes here',
          'assets': [
            {
              'name': 'modlinq-2.1.0-linux-x64.zip',
              'browser_download_url': 'https://example.test/linux.zip',
              'size': 1234,
            },
            {
              'name': 'modlinq-2.1.0-windows-x64.zip',
              'browser_download_url': 'https://example.test/windows.zip',
              'size': 5678,
            },
            {
              'name': 'modlinq-setup-2.1.0.exe',
              'browser_download_url': 'https://example.test/setup.exe',
              'size': 4321,
            },
            {
              'name': 'SHA256SUMS.txt',
              'browser_download_url': 'https://example.test/SHA256SUMS.txt',
              'size': 90,
            },
          ],
        };

    test('carries the installer asset alongside the portable zip', () async {
      final svc = UpdateService(
        client: MockClient((_) async => http.Response(
              jsonEncode(release('v2.1.0')),
              200,
            )),
      );

      final info = await svc.checkForUpdate(current: '2.0.0');

      expect(info!.installerName, 'modlinq-setup-2.1.0.exe');
      expect(info.installerUrl, 'https://example.test/setup.exe');
    });

    test('a release without an installer still updates the portable copy', () async {
      final json = release('v2.1.0');
      (json['assets'] as List).removeWhere(
        (a) => (a as Map)['name'] == 'modlinq-setup-2.1.0.exe',
      );

      final svc = UpdateService(
        client: MockClient((_) async => http.Response(jsonEncode(json), 200)),
      );

      final info = await svc.checkForUpdate(current: '2.0.0');

      expect(info, isNotNull);
      expect(info!.installerUrl, isNull);
    });

    test('returns info when the release is newer', () async {
      final svc = UpdateService(
        client: MockClient((_) async => http.Response(
              jsonEncode(release('v2.1.0')),
              200,
            )),
      );
      final info = await svc.checkForUpdate(current: '2.0.0');
      expect(info, isNotNull);
      expect(info!.version, '2.1.0');
      expect(info.assetName.endsWith(UpdateService.platformAssetSuffix()), isTrue);
      expect(info.checksumUrl, 'https://example.test/SHA256SUMS.txt');
    });

    test('returns null when already current', () async {
      final svc = UpdateService(
        client: MockClient((_) async => http.Response(
              jsonEncode(release('v2.0.0')),
              200,
            )),
      );
      expect(await svc.checkForUpdate(current: '2.0.0'), isNull);
    });

    test('returns null when the api errors', () async {
      final svc = UpdateService(
        client: MockClient((_) async => http.Response('nope', 404)),
      );
      expect(await svc.checkForUpdate(current: '2.0.0'), isNull);
    });

    test('returns null when no asset matches this platform', () async {
      final svc = UpdateService(
        client: MockClient((_) async => http.Response(
              jsonEncode({
                'tag_name': 'v9.9.9',
                'body': '',
                'assets': [
                  {
                    'name': 'source.tar.gz',
                    'browser_download_url': 'https://example.test/src',
                    'size': 1,
                  }
                ],
              }),
              200,
            )),
      );
      expect(await svc.checkForUpdate(current: '2.0.0'), isNull);
    });
  });

  group('checksum verification', () {
    test('accepts a matching digest and rejects a wrong one', () async {
      final tmp = await Directory.systemTemp.createTemp('modlinq-sum');
      addTearDown(() => tmp.delete(recursive: true));
      final f = File('${tmp.path}/a.bin')..writeAsStringSync('hello');
      // sha256("hello")
      const good =
          '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824';
      final svc = UpdateService();
      expect(await svc.verifyChecksum(f, good), isTrue);
      expect(await svc.verifyChecksum(f, 'de' * 32), isFalse);
    });
  });

  group('swap script', () {
    test('waits for the pid before copying, then relaunches', () {
      final s = UpdateService.buildSwapScript(
        processId: 4242,
        stagingPath: '/tmp/stage',
        installPath: '/opt/app',
        exeName: 'modlinq',
      );
      expect(s, contains('4242'));
      expect(s, contains('/tmp/stage'));
      expect(s, contains('/opt/app'));
      expect(s, contains('modlinq'));
      // the wait must come before the copy, or we clobber a running binary
      final waitAt = Platform.isWindows ? s.indexOf('tasklist') : s.indexOf('kill -0');
      final copyAt = Platform.isWindows ? s.indexOf('xcopy') : s.indexOf('cp -a');
      expect(waitAt, greaterThanOrEqualTo(0));
      expect(copyAt, greaterThan(waitAt));
    });

    for (final windows in [true, false]) {
      test('${windows ? 'windows' : 'posix'} script clears old assets before copying', () {
        final s = UpdateService.buildSwapScript(
          processId: 4242,
          stagingPath: windows ? r'C:\stage' : '/tmp/stage',
          installPath: windows ? r'C:\Program Files\Modlinq' : '/opt/app',
          exeName: 'modlinq',
          windows: windows,
        );
        final waitAt = s.indexOf(windows ? 'tasklist' : 'kill -0');
        final clearAt = s.indexOf(windows
            ? r'rmdir /S /Q "C:\Program Files\Modlinq\data\flutter_assets"'
            : 'rm -rf "/opt/app/data/flutter_assets"');
        final copyAt = s.indexOf(windows ? 'xcopy' : 'cp -a');

        expect(clearAt, greaterThan(waitAt));
        expect(copyAt, greaterThan(clearAt));
        // only when the update brings its own, so a broken staging never
        // leaves the app without any assets
        expect(s, contains(windows ? r'if exist "C:\stage\data\flutter_assets\"' : '[ -d "/tmp/stage/data/flutter_assets" ]'));
      });
    }

    test('refuses an install path it could wipe', () {
      for (final bad in ['', '/', 'relative/dir']) {
        expect(
          () => UpdateService.buildSwapScript(
            processId: 1,
            stagingPath: '/tmp/stage',
            installPath: bad,
            exeName: 'modlinq',
            windows: false,
          ),
          throwsArgumentError,
          reason: bad,
        );
      }
    });
  });

  group('the release this build came from', () {
    test('is asked for by its exact tag', () async {
      final asked = <Uri>[];
      final info = await UpdateService(
        client: MockClient((request) async {
          asked.add(request.url);
          return http.Response(
            jsonEncode({
              'tag_name': 'v2.1.0-dev.3',
              'assets': [
                {
                  'name': 'modlinq-2.1.0-dev.3-${UpdateService.platformAssetSuffix()}',
                  'browser_download_url': 'https://dl/app',
                  'size': 5,
                },
              ],
            }),
            200,
          );
        }),
      ).releaseForVersion('2.1.0-dev.3');

      expect(info?.version, '2.1.0-dev.3');
      expect(info?.assetUrl, 'https://dl/app');
      expect(asked.single.path, endsWith('/releases/tags/v2.1.0-dev.3'));
    });

    test('may be missing, which is not the same as no answer', () async {
      UpdateService answering(int status) => UpdateService(
        client: MockClient((_) async => http.Response('{}', status)),
      );
      expect(await answering(404).releaseForVersion('9.9.9'), isNull);
      await expectLater(
        answering(500).releaseForVersion('9.9.9'),
        throwsA(isA<HttpException>()),
      );
    });
  });

  test('a download arrives whole and is held against its sum', () async {
    final body = List.generate(300000, (i) => i * 7 % 251);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      request.response
        ..contentLength = body.length
        ..add(body);
      await request.response.close();
    });

    final service = UpdateService();
    final progress = <(int, int)>[];
    final file = await service.downloadAsset(
      UpdateInfo(
        version: '9.9.9',
        tag: 'v9.9.9',
        notes: '',
        assetName: 'app.zip',
        assetUrl: 'http://${server.address.host}:${server.port}/app.zip',
        assetSize: body.length,
      ),
      onProgress: (received, total) => progress.add((received, total)),
    );
    addTearDown(() => file.parent.deleteSync(recursive: true));

    expect(p.basename(file.path), 'app.zip');
    expect(file.readAsBytesSync(), body);
    expect(progress.last, (1000, 1000));
    final sum = '${sha256.convert(body)}';
    expect(await service.verifyChecksum(file, sum.toUpperCase()), isTrue);
    expect(await service.verifyChecksum(file, 'f' * 64), isFalse);
  });

  group('app version', () {
    test('appVersion matches the pubspec version', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      final m = RegExp(r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)',
              multiLine: true)
          .firstMatch(pubspec);
      expect(m, isNotNull, reason: 'no version line in pubspec.yaml');
      expect(appVersion, m!.group(1));
    });
  });
}
