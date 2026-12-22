import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/games/wuwa_module.dart';
import 'package:modlinq/l10n/app_localizations.dart';
import 'package:modlinq/screens/settings/xxmi_paths_form.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/services/xxmi_mods_detection.dart';
import 'package:modlinq/utils/state_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Answers each scan when the test says so, and counts how often it ran.
class _FakeDetector extends XxmiModsDetector {
  Completer<List<String>> pending = Completer();
  int calls = 0;

  @override
  Future<List<String>> detect(String gameKey) {
    calls++;
    return pending.future;
  }
}

/// One test on purpose: the l10n delegate loads assets/l10n/en.json off
/// rootBundle, which is real i/o.
void main() {
  testWidgets('detect fills, offers a pick or reports the XXMI Game folder', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({});
    final tmp = Directory.systemTemp.createTempSync('xxmi_detect_button_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    final config = ConfigService(prefs!, configDirectory: tmp.path);
    final detector = _FakeDetector();

    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
    }

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: const [Locale('en')],
        home: ProviderScope(
          overrides: [
            configServiceProvider.overrideWith((ref) async => config),
            xxmiModsDetectorProvider.overrideWithValue(detector),
          ],
          child: const Scaffold(body: XxmiPathsForm(game: WuwaModule())),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await settle();

    final button = find.byKey(const ValueKey('setting-detect'));
    final field = find.descendant(
      of: find.byKey(const ValueKey('setting-path-save_mods_path_ww')),
      matching: find.byType(TextField),
    );
    String gameFolder() => tester.widget<TextField>(field).controller!.text;

    // 1. While scanning: progress, and a second click starts nothing.
    await tester.tap(button);
    await tester.pump();
    expect(
      find.descendant(of: button, matching: find.byType(CircularProgressIndicator)),
      findsOneWidget,
    );
    expect(tester.widget<ButtonStyleButton>(button).onPressed, isNull);
    await tester.tap(button, warnIfMissed: false);
    expect(detector.calls, 1);

    // 2. One hit fills the field.
    detector.pending.complete(['/games/xxmi/wwmi/Mods']);
    await settle();
    expect(gameFolder(), '/games/xxmi/wwmi/Mods');
    expect(tester.widget<ButtonStyleButton>(button).onPressed, isNotNull);

    // 3. Several hits: a picker, one tap.
    detector.pending = Completer();
    await tester.tap(button);
    await tester.pump();
    detector.pending.complete(['/a/XXMI Launcher/WWMI/Mods', '/b/xxmi/wwmi/Mods']);
    await settle();
    expect(find.text('/a/XXMI Launcher/WWMI/Mods'), findsOneWidget);
    await tester.tap(find.text('/b/xxmi/wwmi/Mods'));
    await settle();
    expect(find.text('/a/XXMI Launcher/WWMI/Mods'), findsNothing);
    expect(gameFolder(), '/b/xxmi/wwmi/Mods');

    // 4. No hit: a snack, and the field keeps its value.
    detector.pending = Completer();
    await tester.tap(button);
    await tester.pump();
    detector.pending.complete(const []);
    await settle();
    expect(find.text('No XXMI Mods folder for Wuthering Waves found'), findsOneWidget);
    expect(gameFolder(), '/b/xxmi/wwmi/Mods');
    expect(detector.calls, 3);
    expect(config.wwSaveModsPath, isNull);
  });
}
