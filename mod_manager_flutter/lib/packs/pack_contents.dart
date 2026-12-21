/// What each game pack holds, shared by the app and `tool/build_packs.dart`.
///
/// Plain Dart on purpose: the build tool runs outside Flutter and imports
/// this file directly.
library;

/// Folders inside each pack, keyed by `GameType.key`. The layout in the zip,
/// in `<appData>/packs/<key>/` and in the repo's `packs/<key>/` is the same.
const Map<String, List<String>> packFolders = {
  'zzz': ['characters'],
  'ww': ['characters_ww'],
  'nte': ['characters_nte', 'nte_loader', 'nte_bundled'],
  'deadlock': ['characters_deadlock'],
  'sp': ['characters_sp'],
  'endfield': ['characters_endfield'],
};

/// Every pack key, in game order.
const List<String> packKeys = ['zzz', 'ww', 'nte', 'deadlock', 'sp', 'endfield'];

/// File inside each pack that lists the others.
const String packManifestName = 'manifest.json';

/// Checksum list published next to the zips.
const String packSumsName = 'SHA256SUMS.txt';

/// Most files one pack may list. Far past any game's icons; reaching it
/// means the pack is broken or built to fill the disk.
const int maxPackFiles = 10000;

/// Release asset name of [key]'s pack for app [version].
String packZipName(String version, String key) {
  if (version.isEmpty || version.contains('/') || version.contains(r'\')) {
    throw ArgumentError.value(version, 'version', 'not a version');
  }
  if (!packKeys.contains(key)) {
    throw ArgumentError.value(key, 'key', 'not a pack');
  }
  return 'modlinq-$version-pack-$key.zip';
}
