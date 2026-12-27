import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../services/update_service.dart';
import 'pack_contents.dart';

/// Most release assets looked at. Releases carry a dozen.
const int _maxAssets = 256;

const Duration _timeout = Duration(seconds: 30);

/// Where one pack zip comes from and the sha256 it must have.
///
/// Exactly one of [localZip] and [url] is set.
class PackSource {
  final String? localZip;
  final String? url;
  final String fileName;
  final String expectedSha256;

  PackSource._({this.localZip, this.url, required this.fileName, required this.expectedSha256}) {
    if ((localZip == null) == (url == null)) throw ArgumentError('set localZip or url');
    if (expectedSha256.length != 64) throw ArgumentError.value(expectedSha256, 'expectedSha256');
  }

  /// The zip in `<installDir>/packs/`, or null when there is none. A zip
  /// without its line in `SHA256SUMS.txt` is refused, never trusted.
  static PackSource? local(String installDir, String key, String version) {
    if (installDir.isEmpty) throw ArgumentError.value(installDir, 'installDir');
    final name = packZipName(version, key);
    final zip = File(p.join(installDir, 'packs', name));
    if (!zip.existsSync()) return null;

    final sums = File(p.join(installDir, 'packs', packSumsName));
    final sum = sums.existsSync()
        ? UpdateService.parseChecksums(sums.readAsStringSync())[name]
        : null;
    if (sum == null) throw StateError('no sha256 for $name');
    return PackSource._(localZip: zip.path, fileName: name, expectedSha256: sum);
  }

  /// The pack asset on the release tagged exactly `v<version>`.
  static Future<PackSource> remote(http.Client client, String key, String version) async {
    final name = packZipName(version, key);
    final asset = await releaseAsset(client, name, version);
    if (asset == null) throw StateError('release v$version has no pack for $key');
    return PackSource._(url: asset.url, fileName: name, expectedSha256: asset.sha256);
  }

  /// Where the release tagged exactly `v<version>` keeps [name], and the sum
  /// it must have: from the release body, else from its `SHA256SUMS.txt`
  /// asset. Null when the release has no such file.
  static Future<({String url, String sha256})?> releaseAsset(
    http.Client client,
    String name,
    String version,
  ) async {
    if (name.isEmpty) throw ArgumentError.value(name, 'name', 'must not be empty');
    if (version.isEmpty) throw ArgumentError.value(version, 'version', 'must not be empty');
    final tagUrl = 'https://api.github.com/repos/${UpdateService.repoSlug}/releases/tags/v$version';

    final res = await client.get(Uri.parse(tagUrl), headers: const {
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'modlinq-packs',
    }).timeout(_timeout);
    if (res.statusCode != 200) throw HttpException('no release v$version: ${res.statusCode}');

    final Object? release = jsonDecode(res.body);
    if (release is! Map<String, dynamic>) throw StateError('release v$version is unreadable');
    final assets = _assetUrls(release['assets']);

    final url = assets[name];
    if (url == null) return null;

    final body = release['body'];
    var sum = body is String ? UpdateService.parseChecksums(body)[name] : null;
    final sumsUrl = assets[packSumsName];
    if (sum == null && sumsUrl != null) {
      final sums = await client.get(Uri.parse(sumsUrl), headers: const {
        'User-Agent': 'modlinq-packs',
      }).timeout(_timeout);
      if (sums.statusCode == 200) sum = UpdateService.parseChecksums(sums.body)[name];
    }
    if (sum == null) throw StateError('no sha256 for $name');
    return (url: url, sha256: sum);
  }

  /// Asset name to download url.
  static Map<String, String> _assetUrls(Object? assets) {
    if (assets is! List) throw StateError('release has no asset list');
    final count = assets.length < _maxAssets ? assets.length : _maxAssets;

    final out = <String, String>{};
    for (var i = 0; i < count; i++) {
      final Object? asset = assets[i];
      if (asset is! Map<String, dynamic>) continue;
      final name = asset['name'];
      final url = asset['browser_download_url'];
      if (name is String && url is String && url.startsWith('https://')) out[name] = url;
    }
    return out;
  }
}
