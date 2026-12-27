import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/games/silver_palace/everlight_pins.dart';
import 'package:modlinq/games/silver_palace/everlight_section.dart';
import 'package:modlinq/games/silver_palace/silver_palace_detection.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/utils/state_providers.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

String _sha(String s) => sha256.convert(utf8.encode(s)).toString();

void main() {
  late Directory tmp;
  late String root;

  void write(String path, String body) {
    File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(body);
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('everlight_section_');
    root = p.join(tmp.path, 'Silver Palace');
    final win64 = p.join(root, 'SilverPalace', 'Binaries', 'Win64');
    Directory(p.join(root, 'SilverPalace', 'Content', 'Paks')).createSync(recursive: true);
    write(p.join(win64, SilverPalaceDetection.shippingExe), 'exe');
    write(p.join(win64, SilverPalaceDetection.baseDll), 'base');
    write(p.join(root, 'SilverPalace', 'Saved', 'Version', 'Version.txt'), '1.0.1.16\r\n');
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> pumpSection(
    WidgetTester tester, {
    required String gamePath,
    required Map<String, EverlightPin> pins,
  }) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    final config = ConfigService(prefs!, configDirectory: tmp.path);
    final saved = await tester.runAsync(() => config.setGamePathOf('sp', gamePath));
    expect(saved, isTrue);
    await tester.pumpWidget(
      MaterialApp(
        home: ProviderScope(
          overrides: [configServiceProvider.overrideWith((ref) async => config)],
          child: Scaffold(
            body: SingleChildScrollView(child: EverlightSection(pins: pins)),
          ),
        ),
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
  }

  testWidgets('unknown build shows unsupported, install disabled, credit and launch option',
      (tester) async {
    await pumpSection(tester, gamePath: root, pins: const {});
    expect(find.text('Everlight loader'), findsOneWidget);
    expect(find.text('Game version not supported'), findsOneWidget);
    final install = tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Install'));
    expect(install.onPressed, isNull);
    expect(find.text('Remove'), findsNothing);
    expect(
      find.text('Everlight by Daturaxoxo (Aurora), used under the Aurora Application License'),
      findsOneWidget,
    );
    expect(find.text('github.com/Daturaxoxo/Aurora'), findsOneWidget);
    expect(
      find.text('WINEDLLOVERRIDES="qnetworklistmanager=d;dbghelp=n,b" %command%'),
      findsOneWidget,
    );
    expect(find.byTooltip('Copy launch option'), findsOneWidget);
    expect(find.textContaining('Never loaded yet.'), findsOneWidget);
  }, skip: !Platform.isLinux);

  testWidgets('known build offers Install and asks every time', (tester) async {
    final pins = {
      _sha('exe'): EverlightPin(
        gameVersion: '1.0.1.16',
        commit: 'a' * 40,
        baseDllSha256: _sha('base'),
        sha256ByRepoPath: {
          everlightWrapperPath: _sha('w'),
          everlightAsiPath: _sha('a'),
          everlightSigPath: _sha('s'),
        },
      ),
    };
    await pumpSection(tester, gamePath: root, pins: pins);
    expect(find.text('Not installed'), findsOneWidget);

    final button = find.widgetWithText(OutlinedButton, 'Install');
    expect(tester.widget<OutlinedButton>(button).onPressed, isNotNull);
    for (var round = 0; round < 2; round++) {
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.text('Install Everlight?'), findsOneWidget);
      expect(
        find.text(
          'Everlight injects code into Silver Palace. AntiCheatExpert can detect it and ban your account.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Install Everlight?'), findsNothing);
    }
    final leftovers = tmp.listSync().whereType<Directory>().where(
      (d) => p.basename(d.path).startsWith('.modlinq-everlight'),
    );
    expect(leftovers, isEmpty);
    expect(
      Directory(root).listSync().where((e) => p.basename(e.path).startsWith('.modlinq-everlight')),
      isEmpty,
    );
  });

  testWidgets('no valid game folder shows the note', (tester) async {
    await pumpSection(tester, gamePath: p.join(tmp.path, 'nowhere'), pins: const {});
    expect(find.text('Set a valid game folder to manage Everlight.'), findsOneWidget);
    expect(find.text('Everlight loader'), findsNothing);
  });
}
