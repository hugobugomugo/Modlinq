import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:modlinq/utils/cover_grid_delegate.dart';
import 'package:modlinq/utils/cover_ratios.dart';

/// A 2x1 and a 1x2 pixel png.
final _wide = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAAD0lEQVR4nGP4z8Dwn4EBAAj+Af9IxWaQAAAAAElFTkSuQmCC',
);
final _tall = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAACCAIAAAAW4yFwAAAAEElEQVR4nGP4z8DA8J+BAQAJ/gH/0XMdIAAAAABJRU5ErkJggg==',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> showGrid(WidgetTester tester, List<double> ratios) =>
      tester.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 210,
              height: 300,
              child: GridView.builder(
                gridDelegate: CoverGridDelegate(
                  columns: 2,
                  spacing: 10,
                  footerHeight: 20,
                  coverRatios: ratios,
                ),
                itemCount: ratios.length,
                itemBuilder: (_, index) => Text('$index', key: ValueKey(index)),
              ),
            ),
          ),
        ),
      );

  testWidgets('a tile goes under the shortest column', (tester) async {
    await showGrid(tester, [0.5, 1, 2]);

    expect(
      tester.getRect(find.byKey(const ValueKey(0))),
      const Rect.fromLTWH(0, 0, 100, 220),
    );
    expect(
      tester.getRect(find.byKey(const ValueKey(1))),
      const Rect.fromLTWH(110, 0, 100, 120),
    );
    expect(
      tester.getRect(find.byKey(const ValueKey(2))),
      const Rect.fromLTWH(110, 130, 100, 70),
    );
  });

  testWidgets('only tiles near the view are built, the last is reachable', (
    tester,
  ) async {
    await showGrid(tester, [
      for (var i = 0; i < 200; i++) const [0.5, 1.0, 2.0][i % 3],
    ]);
    expect(find.byType(Text).evaluate().length, lessThan(20));

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey(199)),
      800,
      maxScrolls: 100,
    );
    expect(find.byKey(const ValueKey(199)), findsOneWidget);
    expect(find.byKey(const ValueKey(0)), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('ratios', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('cover_ratio_'));
    tearDown(() => tmp.deleteSync(recursive: true));

    test('come from the file and follow a replaced cover', () async {
      final cover = File(p.join(tmp.path, 'preview.png'))
        ..writeAsBytesSync(_wide);
      final ratios = CoverRatios();
      expect(ratios.of(cover.path), CoverRatios.fallback);

      expect(await ratios.measure([cover.path]), isTrue);
      expect(ratios.of(cover.path), 2);
      expect(await ratios.measure([cover.path]), isFalse);

      cover
        ..writeAsBytesSync(_tall)
        ..setLastModifiedSync(DateTime(2030));
      expect(await ratios.measure([cover.path]), isTrue);
      expect(ratios.of(cover.path), 0.5);
    });

    test('a damaged or missing cover stays 16:9', () async {
      final broken = File(p.join(tmp.path, 'preview.png'))
        ..writeAsStringSync('no picture');
      final ratios = CoverRatios();

      expect(
        await ratios.measure([broken.path, p.join(tmp.path, 'gone.png')]),
        isFalse,
      );
      expect(ratios.of(broken.path), CoverRatios.fallback);
      expect(ratios.of(null), CoverRatios.fallback);
    });
  });
}
