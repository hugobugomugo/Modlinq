import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:modlinq/screens/settings/maintenance_page.dart';
import 'package:modlinq/services/broken_mods.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/utils/state_providers.dart';

/// Settings > Maintenance says how many mods the old import broke, and the
/// confirm dialog names every one before anything is moved.
void main() {
  testWidgets('the reinstall button shows the count and names', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('broken_button_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    SharedPreferences.setMockInitialValues({});
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    final config = ConfigService(prefs!, configDirectory: tmp.path);

    const scan = BrokenModScan(
      mods: [
        BrokenMod(name: 'Chen', modId: 2, parts: ['Chen - Textures']),
        BrokenMod(
          name: 'Kay',
          modId: 1,
          parts: ['Kay - Buffers', 'Kay - Meshes'],
        ),
      ],
      unnamed: 1,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          configServiceProvider.overrideWith((ref) async => config),
          brokenModsProvider.overrideWith((ref) async => scan),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: MaintenanceSettingsPage()),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('2 broken mods found (3 split parts)'), findsOneWidget);
    expect(find.textContaining('1 older install'), findsOneWidget);
    expect(find.textContaining('·'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('setting-reinstall_broken')));
    await tester.pumpAndSettle();

    expect(find.text('Reinstall 2 broken mods?'), findsOneWidget);
    expect(find.text('Chen'), findsOneWidget);
    expect(find.text('Kay'), findsOneWidget);
    expect(find.text('2 split parts'), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Reinstall 2 broken mods?'), findsNothing);
    expect(find.text('2 broken mods found (3 split parts)'), findsOneWidget);
  });

  testWidgets('nothing broken disables the button', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          brokenModsProvider.overrideWith((ref) async => BrokenModScan.empty),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: MaintenanceSettingsPage()),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('No broken mods found'), findsOneWidget);
    final button = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('setting-reinstall_broken')),
    );
    expect(button.onPressed, isNull);
  });
}
