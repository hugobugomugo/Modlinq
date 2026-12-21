/// Pinned Everlight builds from Aurora (https://github.com/Daturaxoxo/Aurora),
/// downloaded at runtime and checked byte for byte before anything reaches the
/// game folder.
library;

/// One Aurora commit and the game build it is known to work with.
class EverlightPin {
  /// Silver Palace version this pin was made for, from `Version.txt`.
  final String gameVersion;

  /// Full 40-hex Aurora commit the files are downloaded from.
  final String commit;

  /// sha256 of `SilverPalaceClient-Win64-ShippingBase.dll`. A build counts as
  /// supported only when the exe and this DLL both match.
  final String baseDllSha256;

  /// sha256 of each file in [everlightRepoPaths] at [commit].
  final Map<String, String> sha256ByRepoPath;

  const EverlightPin({
    required this.gameVersion,
    required this.commit,
    required this.baseDllSha256,
    required this.sha256ByRepoPath,
  });
}

const String everlightRepoBase =
    'https://raw.githubusercontent.com/Daturaxoxo/Aurora';

const String everlightWrapperPath = 'Bin/sp/Wrappers/dbghelp.dll';
const String everlightAsiPath = 'Bin/sp/Everlight.asi';
const String everlightSigPath = 'Bin/sp/Configurations/Everlight.sig';

const List<String> everlightRepoPaths = [
  everlightWrapperPath,
  everlightAsiPath,
  everlightSigPath,
];

/// Keyed by the lowercase sha256 of `SilverPalaceClient-Win64-Shipping.exe`.
/// Entries are only ever added: Remove and the foreign-wrapper check rely on
/// every wrapper hash Modlinq has ever placed.
const Map<String, EverlightPin> everlightPins = {
  // Bureau labels this exe hash 1.0.1.11; the pin rests on an exe-hash match only.
  'a100d60c3fd46452060778bcb6931c290382a3a83080717ee4e717eebcda0b45':
      EverlightPin(
    gameVersion: '1.0.1.16',
    commit: 'bbd64e4292855c11ae9f3e0e635cab934e703197',
    baseDllSha256:
        'e653a4c3847d6e999549267ececaa9cdae10d0c7c74245ca7f029b8c2fa3b0f1',
    sha256ByRepoPath: {
      everlightWrapperPath:
          'e89d0b88b085df15967a4ba4fb8c870b9b200901b3c9e697eb1d486e2cbae333',
      everlightAsiPath:
          '334263494b4794cc7af6dbc7fc93df325dc75361e9925a21d9bb71b949ba2f1d',
      everlightSigPath:
          '3463785fb9ee0fc5c4901686613e33fd5c49deee9fd978691bfe6180b548d73a',
    },
  ),
};

/// `Win64/Everlight/Configuration/Everlight.cfg`, the same bytes Silver Palace
/// Bureau writes: pak loading on, Lua and third-party modules off.
const String everlightCfg =
    '[security]\r\n'
    'root_loading = true\r\n'
    'lua_scripting = false\r\n'
    'third_party_modules = false\r\n';

/// Everlight and its wrapper log next to the host exe, so the game's log is
/// `Win64/Everlight.log`.
const String everlightLogRelative = 'Everlight.log';

const int everlightMaxFileBytes = 8 * 1024 * 1024;

const int _maxPins = 256;

final RegExp _commitPattern = RegExp(r'^[0-9a-f]{40}$');
final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');
final RegExp _loopbackBase = RegExp(r'^http://127\.0\.0\.1:[0-9]{1,5}$');

/// Download URL of [repoPath] at [commit]. Only the Aurora repository is
/// accepted as [base]; a `http://127.0.0.1:<port>` base exists for tests.
String everlightUrl(String base, String commit, String repoPath) {
  if (base != everlightRepoBase && !_loopbackBase.hasMatch(base)) {
    throw ArgumentError.value(base, 'base', 'not the Aurora repository');
  }
  if (!_commitPattern.hasMatch(commit)) {
    throw ArgumentError.value(commit, 'commit', 'not a 40-hex commit');
  }
  if (!everlightRepoPaths.contains(repoPath)) {
    throw ArgumentError.value(repoPath, 'repoPath', 'not a pinned file');
  }
  return '$base/$commit/$repoPath';
}

/// Every wrapper hash in [pins].
Set<String> knownWrapperHashes(Map<String, EverlightPin> pins) {
  if (pins.length > _maxPins) {
    throw ArgumentError.value(pins.length, 'pins', 'too many pins');
  }
  final hashes = <String>{};
  for (final pin in pins.values) {
    final hash = pin.sha256ByRepoPath[everlightWrapperPath];
    if (hash == null || !_sha256Pattern.hasMatch(hash)) {
      throw StateError('pin ${pin.commit} has no valid wrapper hash');
    }
    final _ = hashes.add(hash);
  }
  return hashes;
}
