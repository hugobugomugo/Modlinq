import 'dart:io';

import '../services/platform_service_factory.dart';

/// Most entries looked at in one game mods folder.
const int _maxEntries = 100000;

/// Removes the mod links Modlinq put into a 3DMigoto mods folder. ZZZ and
/// Wuthering Waves install mods as links, so undoing them is removing the
/// links and nothing else. Real folders in there belong to the user and stay.
Future<void> removeModLinks(String? saveModsPath) async {
  if (saveModsPath == null || saveModsPath.isEmpty) return;
  final dir = Directory(saveModsPath);
  if (!dir.existsSync()) return;

  final entries = dir.listSync(followLinks: false);
  if (entries.length > _maxEntries) throw StateError('more than $_maxEntries entries in $saveModsPath');

  final platform = PlatformServiceFactory.getInstance();
  final stuck = <String>[];
  for (final entry in entries) {
    if (!await platform.isModLink(entry.path)) continue;
    if (!await platform.removeModLink(entry.path)) stuck.add(entry.path);
  }
  if (stuck.isNotEmpty) throw StateError('links still in place: ${stuck.join(', ')}');
}
