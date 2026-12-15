import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/games/silver_palace/silver_palace_module.dart';
import 'package:modlinq/screens/settings/hidden_mods_list.dart';
import 'package:modlinq/screens/settings/path_picker_field.dart';
import 'package:modlinq/services/config_service.dart';
import 'package:modlinq/utils/state_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory tmp;
  late ConfigService config;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = Directory.systemTemp.createTempSync('settings_widgets_');
    config = ConfigService(await SharedPreferences.getInstance(), configDirectory: tmp.path);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<void> pump(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [configServiceProvider.overrideWith((ref) async => config)],
        child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child))),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('hidden mods list shows one game and brings a mod back', (tester) async {
    expect(await config.setHiddenMods('sp', ['Alpha', 'Beta']), isTrue);
    expect(await config.setHiddenMods('nte', ['Gamma']), isTrue);

    await pump(tester, const HiddenModsList(game: SilverPalaceModule()));

    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Gamma'), findsNothing);

    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();

    expect(config.hiddenMods('sp'), ['Beta']);
    expect(find.text('Alpha'), findsNothing);
  });

  testWidgets('hidden mods list says when nothing is hidden', (tester) async {
    await pump(tester, const HiddenModsList(game: SilverPalaceModule()));

    expect(
      find.text(
        'Nothing is hidden for Silver Palace. Right-click a mod card and pick Hide '
        'to take it out of the grid without deleting it.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('path picker shows its value and calls Browse', (tester) async {
    final controller = TextEditingController(text: '/games/sp');
    addTearDown(controller.dispose);
    var browsed = 0;

    await pump(
      tester,
      PathPickerField(
        label: 'Silver Palace folder',
        hint: 'Pick the folder',
        controller: controller,
        onBrowse: () => browsed++,
        browseLabel: 'Browse',
      ),
    );

    expect(find.text('/games/sp'), findsOneWidget);
    await tester.tap(find.text('Browse'));
    await tester.pump();

    expect(browsed, 1);
  });
}
