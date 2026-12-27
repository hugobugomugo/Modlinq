import 'dart:io';
import 'dart:isolate';
import 'package:path/path.dart' as path;
import '../models/keybind_info.dart';
import 'app_log.dart';

/// Keybinds by mod folder, plus the warnings and errors met on the way.
typedef KeybindScan = ({
  Map<String, List<KeybindInfo>> keybinds,
  List<LogEntry> problems,
});

class IniParserService {
  static final RegExp _sectionRegex = RegExp(r'^\[([^\]]+)\]$');
  
  static final RegExp _keyValueRegex = RegExp(r'^([^=]+)=(.*)$');
  
  static const List<String> keybindSections = [
    'keyswap',
    'keyup',
    'keydown',
    'keyleft',
    'keyright',
    'keypress',
    'keybind',
    'keybinds',
    'hotkey',
    'hotkeys',
  ];

  Future<List<KeybindInfo>> parseIniFile(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        return [];
      }
      return _parseIniLines(await file.readAsLines());
    } catch (e) {
      AppLog.error('IniParserService: ini file parse failed $filePath: $e');
      return [];
    }
  }

  List<KeybindInfo> _parseIniLines(List<String> lines) {
    final keybinds = <KeybindInfo>[];
    String? currentSection;
    final currentKeys = <String, String>{};

    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith(';') || line.startsWith('#')) {
        continue;
      }

      final sectionMatch = _sectionRegex.firstMatch(line);
      if (sectionMatch != null) {
        _addKeybind(keybinds, currentSection, currentKeys);
        currentKeys.clear();
        currentSection = sectionMatch.group(1);
        continue;
      }

      final keyValueMatch = _keyValueRegex.firstMatch(line);
      if (keyValueMatch == null || currentSection == null) continue;

      final key = keyValueMatch.group(1)?.trim() ?? '';
      if (key.isNotEmpty) {
        currentKeys[key] = keyValueMatch.group(2)?.trim() ?? '';
      }
    }

    _addKeybind(keybinds, currentSection, currentKeys);
    return keybinds;
  }

  void _addKeybind(
    List<KeybindInfo> keybinds,
    String? section,
    Map<String, String> keys,
  ) {
    if (section == null || keys.isEmpty || !_isKeybindSection(section)) return;
    keybinds.add(KeybindInfo(section: section, keys: Map.of(keys)));
  }

  bool _isKeybindSection(String sectionName) {
    final lowerSection = sectionName.toLowerCase();
    if (lowerSection.startsWith('key')) {
      return true;
    }
    return keybindSections.any((keyword) => lowerSection.contains(keyword));
  }

  /// Writes [values] over the matching keys of [section] in [lines], in
  /// place. Keys match case-insensitively; values for keys the section does
  /// not have are dropped. Returns how many lines changed.
  static int applyKeybindEdits(
    List<String> lines,
    String section,
    Map<String, String> values,
  ) {
    if (section.isEmpty) {
      throw ArgumentError.value(section, 'section', 'must not be empty');
    }

    final header = '[${section.toLowerCase()}]';
    final pending = Map<String, String>.of(values);
    var inSection = false;

    for (var i = 0; i < lines.length && pending.isNotEmpty; i++) {
      final trimmed = lines[i].trim();
      if (trimmed.toLowerCase() == header) {
        inSection = true;
        continue;
      }
      if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
        if (inSection) break;
        continue;
      }

      final eq = trimmed.indexOf('=');
      if (!inSection || eq < 0) continue;

      final fieldKey = trimmed.substring(0, eq).trim();
      final match = _keyIgnoringCase(pending, fieldKey);
      if (match == null) continue;
      lines[i] = '$fieldKey = ${pending.remove(match)}';
    }

    return values.length - pending.length;
  }

  /// Writes the user's settings in [old] over those in [fresh], in place:
  /// the hotkeys of `[Key...]` sections and the `persist` variables, whose
  /// values the game remembers. The rest, such as which values a key cycles
  /// through, is the author's.
  ///
  /// A setting is the same when its section and key are. One that the two
  /// repeat a different number of times was rebuilt and stays the author's.
  /// Returns how many lines changed.
  static int carrySettings(List<String> old, List<String> fresh) {
    final kept = _settingsIn(old);
    var changed = 0;
    for (final MapEntry(key: setting, value: lines)
        in _settingsIn(fresh).entries) {
      final from = kept[setting];
      if (from == null || from.length != lines.length) continue;

      for (var i = 0; i < lines.length; i++) {
        final line = fresh[lines[i]];
        final value = _valueIn(old[from[i]]);
        if (value.isEmpty || value == _valueIn(line)) continue;
        final key = line.substring(0, line.indexOf('=') + 1);
        fresh[lines[i]] = '$key $value${line.endsWith('\r') ? '\r' : ''}';
        changed++;
      }
    }
    return changed;
  }

  static String _valueIn(String line) =>
      line.substring(line.indexOf('=') + 1).trim();

  /// Where [lines] hold a setting of the user's, by section and key.
  static Map<String, List<int>> _settingsIn(List<String> lines) {
    final found = <String, List<int>>{};
    var section = '';
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim().toLowerCase();
      final header = _sectionRegex.firstMatch(line)?.group(1);
      if (header != null) section = header.trim();
      if (header != null || line.startsWith(';')) continue;

      final words = _keyValueRegex.firstMatch(line)?.group(1)?.trim();
      if (words == null) continue;
      final key = words.split(RegExp(r'\s+'));
      final isSetting = section.startsWith('key')
          ? words == 'key' || words == 'back'
          : key.contains('persist');
      if (isSetting) (found['$section\n${key.last}'] ??= []).add(i);
    }
    return found;
  }

  static String? _keyIgnoringCase(Map<String, String> map, String key) {
    final lower = key.toLowerCase();
    for (final candidate in map.keys) {
      if (candidate.toLowerCase() == lower) return candidate;
    }
    return null;
  }

  Future<List<String>> findIniFiles(String directoryPath) async {
    try {
      final dir = Directory(directoryPath);
      if (!await dir.exists()) {
        AppLog.warn('IniParserService: directory does not exist: $directoryPath');
        return [];
      }

      final iniFiles = <String>[];
      
      await for (final entity in dir.list(recursive: true)) {
        if (entity is File && entity.path.toLowerCase().endsWith('.ini')) {
          AppLog.debug('IniParserService: found ini file: ${entity.path}');
          iniFiles.add(entity.path);
        }
      }

      AppLog.debug('IniParserService: found ${iniFiles.length} ini files in $directoryPath');
      return iniFiles;
    } catch (e) {
      AppLog.error('IniParserService: ini file search failed in $directoryPath: $e');
      return [];
    }
  }

  Future<CharacterKeybinds?> parseCharacterDirectory(
    String characterId,
    String directoryPath,
  ) async {
    try {
      final iniFiles = await findIniFiles(directoryPath);
      if (iniFiles.isEmpty) {
        return null;
      }

      final allKeybinds = <KeybindInfo>[];

      for (final iniFile in iniFiles) {
        final keybinds = await parseIniFile(iniFile);
        allKeybinds.addAll(keybinds);
      }

      if (allKeybinds.isEmpty) {
        return null;
      }

      return CharacterKeybinds(
        characterId: characterId,
        keybinds: allKeybinds,
        iniFilePath: iniFiles.first,
      );
    } catch (e) {
      AppLog.error('IniParserService: directory parse failed $directoryPath: $e');
      return null;
    }
  }

  /// Reads the keybinds of every folder in [folders], each once, in the
  /// background: while the window is covered, the UI isolate gets through
  /// about one file per second. The log belongs to the UI isolate, so what
  /// went wrong comes back with the result instead of being written here.
  static Future<KeybindScan> scanFolders(Set<String> folders) async {
    if (folders.contains('')) {
      throw ArgumentError.value(folders, 'folders', 'must not hold a blank path');
    }
    if (folders.isEmpty) {
      return (keybinds: <String, List<KeybindInfo>>{}, problems: <LogEntry>[]);
    }
    return Isolate.run(() => _scanFolders(folders));
  }

  static Future<KeybindScan> _scanFolders(Set<String> folders) async {
    final parser = IniParserService();
    final keybinds = <String, List<KeybindInfo>>{};
    final problems = <LogEntry>[];

    for (final folder in folders) {
      AppLog.clear();
      final found = await parser.parseCharacterDirectory(folder, folder);
      if (found != null) keybinds[folder] = found.keybinds;
      for (final entry in AppLog.recent()) {
        if (entry.level.index >= LogLevel.warn.index) problems.add(entry);
      }
    }
    return (keybinds: keybinds, problems: problems);
  }

  Future<Map<String, CharacterKeybinds>> parseAllCharacters(
    String saveModsPath,
  ) async {
    try {
      final saveModsDir = Directory(saveModsPath);
      if (!await saveModsDir.exists()) {
        AppLog.warn('IniParserService: saveModsPath does not exist: $saveModsPath');
        return {};
      }

      final characterKeybinds = <String, CharacterKeybinds>{};
      AppLog.debug('IniParserService: scanning $saveModsPath for keybinds...');

      await for (final entity in saveModsDir.list()) {
        if (entity is Directory) {
          final characterId = path.basename(entity.path);
          
          if (characterId.startsWith('.') || characterId.startsWith('__')) {
            continue;
          }

          AppLog.debug('IniParserService: checking folder $characterId...');
          final keybinds = await parseCharacterDirectory(
            characterId,
            entity.path,
          );

          if (keybinds != null) {
            AppLog.debug('IniParserService: found ${keybinds.keybinds.length} keybinds for $characterId');
            characterKeybinds[characterId] = keybinds;
          } else {
            AppLog.debug('IniParserService: no ini files found in $characterId');
          }
        }
      }

      AppLog.debug('IniParserService: keybinds found for ${characterKeybinds.length} folders total');
      return characterKeybinds;
    } catch (e) {
      AppLog.error('IniParserService: parsing all characters failed in $saveModsPath: $e');
      return {};
    }
  }
}
