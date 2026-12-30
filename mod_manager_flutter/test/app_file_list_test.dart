import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/integrity/app_file_list.dart';
import 'package:modlinq/packs/pack_manifest.dart';

/// The list of files a release ships, which "Check files" compares an
/// install against. Anything malformed is refused, never half-read.
void main() {
  final sha = 'a' * 64;

  String listJson({
    String version = '9.9.9',
    String platform = 'linux-x64',
    List<Map<String, Object>>? files,
  }) => jsonEncode({
    'version': version,
    'platform': platform,
    'files':
        files ??
        [
          {'path': 'modlinq', 'bytes': 3, 'sha256': sha},
        ],
  });

  test('a list survives encode and decode', () {
    final list = AppFileList(
      version: '9.9.9',
      platform: 'windows-x64',
      files: [
        PackFile(path: 'data/icudtl.dat', bytes: 7, sha256: sha),
        PackFile(path: 'modlinq.exe', bytes: 3, sha256: 'b' * 64),
      ],
    );

    final back = AppFileList.decode(list.encode());

    expect(back.version, '9.9.9');
    expect(back.platform, 'windows-x64');
    expect(back.files.map((f) => '${f.path} ${f.bytes} ${f.sha256}'), [
      'data/icudtl.dat 7 $sha',
      'modlinq.exe 3 ${'b' * 64}',
    ]);
  });

  test('decode refuses anything malformed', () {
    final file = {'path': 'modlinq', 'bytes': 3, 'sha256': sha};
    final bad = {
      'unknown platform': listJson(platform: 'mac-arm'),
      'empty version': listJson(version: ''),
      'path outside the install': listJson(
        files: [
          {'path': '../x', 'bytes': 1, 'sha256': sha},
        ],
      ),
      'path listed twice': listJson(files: [file, file]),
      'bad sha256': listJson(
        files: [
          {'path': 'modlinq', 'bytes': 1, 'sha256': 'xyz'},
        ],
      ),
      'too many files': listJson(
        files: [
          for (var i = 0; i <= maxAppFiles; i++)
            {'path': 'f$i', 'bytes': 1, 'sha256': sha},
        ],
      ),
      'no file list': '{"version":"9.9.9","platform":"linux-x64"}',
      'not json': 'nope',
    };

    for (final entry in bad.entries) {
      expect(
        () => AppFileList.decode(entry.value),
        throwsFormatException,
        reason: entry.key,
      );
    }
  });

  test('the file name carries version and platform', () {
    expect(
      appFileListName('2.1.10', 'linux-x64'),
      'modlinq-2.1.10-linux-x64-files.json',
    );
    expect(() => appFileListName('', 'linux-x64'), throwsArgumentError);
    expect(() => appFileListName('../2', 'linux-x64'), throwsArgumentError);
    expect(() => appFileListName(r'..\2', 'linux-x64'), throwsArgumentError);
    expect(() => appFileListName('2.1.10', 'mac-arm'), throwsArgumentError);
    expect(appPlatform(windows: true), 'windows-x64');
    expect(appPlatform(windows: false), 'linux-x64');
  });
}
