import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/games/silver_palace/everlight_pins.dart';

void main() {
  final hex64 = RegExp(r'^[0-9a-f]{64}$');

  test('every pin is well-formed', () {
    for (final entry in everlightPins.entries) {
      expect(entry.key, matches(hex64));
      expect(entry.value.commit, matches(RegExp(r'^[0-9a-f]{40}$')));
      expect(entry.value.baseDllSha256, matches(hex64));
      expect(
        entry.value.sha256ByRepoPath.keys.toSet(),
        everlightRepoPaths.toSet(),
      );
      expect(
        entry.value.sha256ByRepoPath.values,
        everyElement(matches(hex64)),
      );
    }
  });

  test('pins include silver palace 1.0.1.16', () {
    const key =
        'a100d60c3fd46452060778bcb6931c290382a3a83080717ee4e717eebcda0b45';
    expect(everlightPins.containsKey(key), isTrue);
    expect(
      everlightPins[key]!.commit,
      'bbd64e4292855c11ae9f3e0e635cab934e703197',
    );
    expect(
      knownWrapperHashes(everlightPins),
      contains(
        'e89d0b88b085df15967a4ba4fb8c870b9b200901b3c9e697eb1d486e2cbae333',
      ),
    );
  });

  test('urls name the commit, never a branch', () {
    final c = 'a' * 40;
    expect(
      everlightUrl(everlightRepoBase, c, everlightAsiPath),
      'https://raw.githubusercontent.com/Daturaxoxo/Aurora/$c/Bin/sp/Everlight.asi',
    );
    expect(
      () => everlightUrl(everlightRepoBase, 'main', everlightAsiPath),
      throwsArgumentError,
    );
    expect(
      () => everlightUrl('https://evil.example', c, everlightAsiPath),
      throwsArgumentError,
    );
    expect(
      () => everlightUrl(everlightRepoBase, c, 'Bin/sp/Plugins/ipc.asi'),
      throwsArgumentError,
    );
  });

  test('loopback base is allowed for tests only', () {
    final c = 'b' * 40;
    expect(
      everlightUrl('http://127.0.0.1:8080', c, everlightSigPath),
      'http://127.0.0.1:8080/$c/Bin/sp/Configurations/Everlight.sig',
    );
    expect(
      () => everlightUrl('http://127.0.0.1.evil.example', c, everlightSigPath),
      throwsArgumentError,
    );
    expect(
      () => everlightUrl('http://127.0.0.1:80@evil.example', c, everlightSigPath),
      throwsArgumentError,
    );
    expect(
      () => everlightUrl(everlightRepoBase, 'A' * 40, everlightSigPath),
      throwsArgumentError,
    );
  });

  test('cfg keeps lua and third-party modules off', () {
    expect(everlightCfg, contains('root_loading = true'));
    expect(everlightCfg, contains('lua_scripting = false'));
    expect(everlightCfg, contains('third_party_modules = false'));
    expect(
      everlightCfg,
      '[security]\r\nroot_loading = true\r\nlua_scripting = false\r\n'
      'third_party_modules = false\r\n',
    );
  });

  test('known wrapper hashes are the union of every pin', () {
    final a = 'a' * 64;
    final b = 'b' * 64;
    final pins = {
      '1' * 64: EverlightPin(
        gameVersion: 'x',
        commit: 'c' * 40,
        baseDllSha256: 'd' * 64,
        sha256ByRepoPath: {
          everlightWrapperPath: a,
          everlightAsiPath: 'e' * 64,
          everlightSigPath: 'f' * 64,
        },
      ),
      '2' * 64: EverlightPin(
        gameVersion: 'y',
        commit: 'c' * 40,
        baseDllSha256: 'd' * 64,
        sha256ByRepoPath: {
          everlightWrapperPath: b,
          everlightAsiPath: 'e' * 64,
          everlightSigPath: 'f' * 64,
        },
      ),
    };
    expect(knownWrapperHashes(pins), {a, b});
    expect(knownWrapperHashes(const {}), isEmpty);
  });
}
