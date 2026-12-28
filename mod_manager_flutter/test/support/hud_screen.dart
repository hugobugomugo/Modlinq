import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:modlinq/l10n/app_localizations.dart';
import 'package:modlinq/theme/hud_theme.dart';

const _fonts = {
  'Silkscreen': ['Silkscreen-Regular', 'Silkscreen-Bold'],
  'IBM Plex Sans': [
    'IBMPlexSans-Regular',
    'IBMPlexSans-Medium',
    'IBMPlexSans-SemiBold',
  ],
  'IBM Plex Mono': ['IBMPlexMono-Regular', 'IBMPlexMono-Medium'],
};

/// Loads the bundled fonts, so a text in a test is as wide as in the app.
Future<void> loadHudFonts() async {
  for (final family in _fonts.entries) {
    final loader = FontLoader(family.key);
    for (final name in family.value) {
      final bytes = File('assets/fonts/$name.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
}

/// Lets real work, such as reading the texts of the app, finish.
Future<void> settleHud(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
}

/// Shows [child] in a window of [size] with the theme and texts of the app,
/// on the providers of [container] when there is one.
Future<void> pumpHud(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(1000, 700),
  Brightness brightness = Brightness.dark,
  List<Override> overrides = const [],
  ProviderContainer? container,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  // The texts are read once and kept, tied to the test that read them.
  rootBundle.clear();
  final app = MaterialApp(
    theme: hudTheme(brightness),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
    ],
    supportedLocales: const [Locale('en')],
    home: Scaffold(body: child),
  );
  await tester.pumpWidget(
    container == null
        ? ProviderScope(overrides: overrides, child: app)
        : UncontrolledProviderScope(container: container, child: app),
  );
  await settleHud(tester);
}
