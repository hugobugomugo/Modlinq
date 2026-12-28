import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/games/game_registry.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/mod_profiles.dart';

class _FakeMods implements SwitchableMods {
  final Set<String> library;
  final Set<String> on;
  final Set<String> stuck;
  final List<String> calls = [];
  String? crashOn;

  _FakeMods(this.library, this.on, {this.stuck = const {}});

  @override
  Future<Set<String>> installed() async => {...library};

  @override
  Future<Set<String>> active() async => {...on};

  @override
  Future<Map<String, String>> setActive(List<String> modNames, bool active) async {
    final failed = <String, String>{};
    for (final name in modNames) {
      if (name == crashOn) throw StateError('killed');
      calls.add('${active ? '+' : '-'}$name');
      if (stuck.contains(name)) {
        failed[name] = 'stuck';
      } else {
        final _ = active ? on.add(name) : on.remove(name);
      }
    }
    return failed;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late ConfigService config;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('mod_profiles_');
    config = ConfigService(
      await SharedPreferences.getInstance(),
      configDirectory: tmp.path,
    );
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  ModProfileSwitcher switcher(_FakeMods mods) =>
      ModProfileSwitcher(config: config, gameKey: 'endfield', mods: mods);

  ModProfiles stored() =>
      ModProfiles.fromJson(config.modProfilesOf('endfield'));

  test('a new profile starts with nothing on and keeps the old one', () async {
    final mods = _FakeMods({'a', 'b', 'c'}, {'a', 'b'});

    final result = await switcher(
      mods,
    ).switchTo(ModProfiles.initial().withNew('Test'), 'Test');

    expect(mods.on, isEmpty);
    expect(result.active, isEmpty);
    expect(stored().current, 'Test');
    expect(stored().selections, {
      'Default': ['a', 'b'],
      'Test': <String>[],
    });
    expect(stored().switching, isFalse);
  });

  test('switching back restores the selection, mods off first', () async {
    final mods = _FakeMods({'a', 'b', 'c'}, {'a', 'b'});
    final first = await switcher(
      mods,
    ).switchTo(ModProfiles.initial().withNew('Test'), 'Test');
    mods.on.add('c');
    mods.calls.clear();

    final back = await switcher(mods).switchTo(first.profiles, 'Default');

    expect(mods.on, {'a', 'b'});
    expect(mods.calls, ['-c', '+a', '+b']);
    expect(back.profiles.selections['Test'], ['c']);
  });

  test('mods that are on in both profiles are left alone', () async {
    final mods = _FakeMods({'a', 'b'}, {'a'});
    final from = ModProfiles(
      current: 'Default',
      selections: const {
        'Default': [],
        'Both': ['a', 'b'],
      },
    );

    await switcher(mods).switchTo(from, 'Both');

    expect(mods.calls, ['+b']);
  });

  test('deleted and stuck mods are reported, the rest is switched', () async {
    final mods = _FakeMods({'a', 'b'}, {}, stuck: {'b'});
    final from = ModProfiles(
      current: 'Default',
      selections: const {
        'Default': [],
        'Old': ['a', 'b', 'gone'],
      },
    );

    final result = await switcher(mods).switchTo(from, 'Old');

    expect(result.active, {'a'});
    expect(result.failed, ['b']);
    expect(result.missing, ['gone']);
  });

  test('mods paused by the off switch stay in the profile', () async {
    final mods = _FakeMods({'a', 'b'}, {});

    final result = await switcher(mods).switchTo(
      ModProfiles.initial().withNew('Test'),
      'Test',
      paused: ['a', 'b', 'from another game'],
    );

    expect(result.profiles.selections['Default'], ['a', 'b']);
  });

  test('a switch that was cut off never overwrites either profile', () async {
    final mods = _FakeMods({'a', 'b', 'c'}, {'a', 'b'})..crashOn = 'b';
    final from = ModProfiles(
      current: 'Default',
      selections: const {
        'Default': [],
        'Other': ['c'],
      },
    );
    await expectLater(switcher(mods).switchTo(from, 'Other'), throwsStateError);
    expect(stored().switching, isTrue);
    mods.crashOn = null;

    final again = await switcher(mods).switchTo(stored(), 'Other');

    expect(mods.on, {'c'});
    expect(again.profiles.selections, {
      'Default': ['a', 'b'],
      'Other': ['c'],
    });
  });

  test('an unreachable library changes nothing', () async {
    final from = ModProfiles(
      current: 'Default',
      selections: const {
        'Default': ['a'],
        'Test': ['b'],
      },
    );

    await expectLater(
      switcher(_FakeMods({}, {})).switchTo(from, 'Test'),
      throwsStateError,
    );
    expect(config.modProfilesOf('endfield'), isNull);
  });

  test('names are trimmed, unique and limited', () {
    final profiles = ModProfiles.initial().withNew('  Test ');

    expect(profiles.names, ['Default', 'Test']);
    expect(profiles.problemWith(' '), isNotNull);
    expect(profiles.problemWith('tEST'), isNotNull);
    expect(profiles.problemWith('x' * 41), isNotNull);
    expect(profiles.problemWith('Boss'), isNull);
    expect(() => profiles.withNew('test'), throwsArgumentError);
  });

  test('only a profile that is not in use can be removed', () {
    final profiles = ModProfiles.initial().withNew('Test');

    expect(profiles.without('Test').names, ['Default']);
    expect(() => profiles.without('Default'), throwsArgumentError);
    expect(() => profiles.without('nope'), throwsArgumentError);
  });

  test('a renamed mod is followed in every profile', () {
    final profiles = ModProfiles(
      current: 'Default',
      selections: const {
        'Default': ['a'],
        'Test': ['a', 'b'],
      },
    ).withRenamedMod('a', 'z');

    expect(profiles.selections, {
      'Default': ['z'],
      'Test': ['z', 'b'],
    });
  });

  test('unreadable data throws instead of reading as empty', () {
    expect(() => ModProfiles.fromJson('{'), throwsFormatException);
    expect(() => ModProfiles.fromJson('[]'), throwsFormatException);
    expect(ModProfiles.fromJson(null).names, ['Default']);
  });

  test('profiles belong to one game and go with its library', () async {
    expect(await config.setModProfilesOf('zzz', '{}'), isTrue);
    expect(config.modProfilesOf('endfield'), isNull);
    for (final module in GameRegistry.modules) {
      expect(module.libraryKeys, contains('mod_profiles_${module.key}'));
    }
  });

  test('renaming a profile keeps its mods, its place and its use', () {
    final profiles = ModProfiles(
      current: 'Main',
      selections: const {
        'Main': ['a'],
        'Test': ['b'],
      },
      switching: true,
    );

    final renamed = profiles.withRenamed('Main', ' Raid ');
    expect(renamed.names, ['Raid', 'Test']);
    expect(renamed.current, 'Raid');
    expect(renamed.selections['Raid'], ['a']);
    expect(renamed.switching, isTrue);
    expect(renamed.withRenamed('Test', 'TEST').current, 'Raid');
    expect(renamed.withRenamed('Test', 'TEST').names, ['Raid', 'TEST']);

    expect(profiles.problemWith('main'), isNotNull);
    expect(profiles.problemWith('main', renaming: 'Main'), isNull);
    expect(() => profiles.withRenamed('Main', 'test'), throwsArgumentError);
    expect(() => profiles.withRenamed('Main', ' '), throwsArgumentError);
    expect(() => profiles.withRenamed('Gone', 'New'), throwsArgumentError);
  });

  test('a full list of profiles can still be renamed', () {
    final full = ModProfiles(
      current: 'P0',
      selections: {
        for (var i = 0; i < ModProfiles.maxProfiles; i++) 'P$i': const [],
      },
    );

    expect(full.problemWith('New'), isNotNull);
    expect(full.withRenamed('P0', 'New').names, hasLength(50));
  });

  test('a deleted mod leaves every profile', () {
    final profiles = ModProfiles(
      current: 'Main',
      selections: const {
        'Main': ['a', 'b'],
        'Test': ['b', 'c'],
      },
    );

    expect(profiles.withoutMods({'b', 'x'}).selections, {
      'Main': ['a'],
      'Test': ['c'],
    });
  });
}
