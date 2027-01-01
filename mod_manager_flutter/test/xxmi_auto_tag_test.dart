import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/models/game_type.dart';
import 'package:modlinq/services/character_lookup.dart';
import 'package:modlinq/services/gamebanana_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late ConfigService config;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('xxmi_auto_tag_');
    // Must stay inside tmp: without it this writes the real user config.
    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
  });

  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  /// Points [game] at a fresh library holding one folder per name and tags it.
  Future<Map<String, String>> tagged(
    String game,
    List<String> mods, {
    Map<String, int> ids = const {},
    _Client? client,
  }) async {
    final library = p.join(tmp.path, game, 'mods');
    final links = Directory(p.join(tmp.path, game, 'links'))..createSync(recursive: true);
    for (final name in mods) {
      File(p.join(library, name, 'mod.ini')).createSync(recursive: true);
    }
    expect(await config.setXxmiPaths(game, library, links.path), isTrue);
    expect(await config.setCurrentGame(game), isTrue);
    for (final MapEntry(key: name, value: id) in ids.entries) {
      expect(await config.setMarketplaceInstalled(game, id, true, name: name), isTrue);
    }
    final lookup = CharacterLookup(client ?? _Client(const {}));
    final found = await lookup.fill(config, GameTypeX.fromKey(game), mods);
    expect(await lookup.fill(config, GameTypeX.fromKey(game), mods), isEmpty);
    return found;
  }

  test('endfield mods are tagged with endfield operators only', () async {
    final tags = await tagged('endfield', [
      'Yvonne Bikini',
      'Zhuang Fangyi Ink Cheongsam',
      'Billy Kid Racer',
    ]);

    expect(tags, {
      'Yvonne Bikini': 'yvonne',
      'Zhuang Fangyi Ink Cheongsam': 'zhuang_fangyi',
    });
    expect(config.modCharacterTags, tags);
  });

  test('zzz mods are never tagged with an endfield operator', () async {
    expect(await tagged('zzz', ['Yvonne Bikini', 'Billy Kid Racer']), {
      'Billy Kid Racer': 'billy',
    });
  });

  test('GameBanana decides over the name, and nobody asks it twice', () async {
    final client = _Client(const {
      1: ['Jane Doe', 'Character Skins'],
      2: ['Other/Misc'],
    });
    final tags = await tagged(
      'zzz',
      ['Alice Cosplay', 'Alice Menu', 'Gone Ellen'],
      ids: {'Alice Cosplay': 1, 'Alice Menu': 2, 'Gone Ellen': 3},
      client: client,
    );

    expect(tags, {'Alice Cosplay': 'jane', 'Gone Ellen': 'ellen'});
    expect(client.asked, 1);
  });

  test('without an answer marketplace mods wait for the next try', () async {
    final client = _Client(null);
    final tags = await tagged(
      'zzz',
      ['Alice Cosplay', 'Ellen Maid'],
      ids: {'Alice Cosplay': 1},
      client: client,
    );

    expect(tags, {'Ellen Maid': 'ellen'});
    expect(client.asked, 2);
  });

  test('a tag set by hand stays', () async {
    expect(await config.setCurrentGame('zzz'), isTrue);
    expect(await config.setModCharacterTag('Alice Dress', 'belle'), isTrue);

    expect(await tagged('zzz', ['Alice Dress']), isEmpty);
    expect(config.modCharacterTags, {'Alice Dress': 'belle'});
  });
}

/// Answers from a fixed list, or not at all when that is null.
class _Client extends GameBananaClient {
  final Map<int, List<String>>? answers;
  int asked = 0;

  _Client(this.answers);

  @override
  Future<Map<int, List<String>>> labels(List<int> modIds) async {
    asked++;
    final known = answers;
    if (known == null) throw const SocketException('offline');
    return {for (final id in modIds) id: ?known[id]};
  }
}
