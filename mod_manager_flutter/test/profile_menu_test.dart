import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/l10n/app_localizations.dart';
import 'package:modlinq/screens/components/profile_menu.dart';
import 'package:modlinq/services/mod_profiles.dart';

void main() {
  final two = ModProfiles(
    current: 'Default',
    selections: const {'Default': [], 'Test': []},
  );

  // A language file cached by one test never arrives in the next one.
  setUp(rootBundle.clear);

  Future<void> show(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          DefaultMaterialLocalizations.delegate,
          DefaultWidgetsLocalizations.delegate,
        ],
        home: Scaffold(body: Center(child: child)),
      ),
    );
    // The language file is real i/o.
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
  }

  testWidgets('lists the profiles and hands back the one picked', (
    tester,
  ) async {
    final picked = <ProfileChoice>[];
    await show(tester, ProfileMenuButton(profiles: two, onChoice: picked.add));

    await tester.tap(find.byType(ProfileMenuButton));
    await tester.pumpAndSettle();
    expect(find.text('New profile'), findsOneWidget);
    expect(find.text('Delete "Default"'), findsOneWidget);
    await tester.tap(find.text('Test'));
    await tester.pumpAndSettle();

    expect(picked, [(action: ProfileAction.select, name: 'Test')]);
  });

  testWidgets('the only profile cannot be deleted', (tester) async {
    final picked = <ProfileChoice>[];
    await show(
      tester,
      ProfileMenuButton(profiles: ModProfiles.initial(), onChoice: picked.add),
    );

    await tester.tap(find.byType(ProfileMenuButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete "Default"'));
    await tester.pumpAndSettle();

    expect(picked, isEmpty);
  });

  testWidgets('a taken name keeps the dialog open and says why', (
    tester,
  ) async {
    await show(tester, NewProfileDialog(profiles: two));

    await tester.enterText(find.byType(TextField), 'test');
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();

    expect(find.text('This profile already exists'), findsOneWidget);
    expect(find.byType(NewProfileDialog), findsOneWidget);
  });
}
