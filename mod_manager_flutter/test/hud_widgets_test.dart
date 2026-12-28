import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/theme/hud_colors.dart';
import 'package:modlinq/theme/hud_theme.dart';
import 'package:modlinq/theme/hud_widgets.dart';
import 'package:modlinq/theme/pixel_border.dart';

void main() {
  Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      theme: hudTheme(Brightness.dark),
      home: Scaffold(body: Center(child: child)),
    ),
  );

  Color outlineOf(WidgetTester tester, Finder button) {
    final material = tester.widget<Material>(
      find.descendant(of: button, matching: find.byType(Material)),
    );
    return (material.shape! as PixelBorder).side.color;
  }

  Future<void> ctrlF(WidgetTester tester) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  testWidgets('a tick row changes on its text and on its box', (tester) async {
    final changes = <bool>[];
    await show(
      tester,
      HudTickRow(value: false, label: 'Keep my mods', onChanged: changes.add),
    );

    await tester.tap(find.text('Keep my mods'));
    await tester.tap(find.byType(HudTickBox));
    expect(changes, [true, true]);
  });

  testWidgets('a field shows its label above and its error below', (tester) async {
    final controller = TextEditingController(text: 'old');
    addTearDown(controller.dispose);
    final sent = <String>[];
    await show(
      tester,
      HudField(
        label: 'Name',
        controller: controller,
        errorText: 'Taken',
        onSubmitted: sent.add,
      ),
    );

    final field = tester.getRect(find.byType(TextField));
    expect(tester.getRect(find.text('Name')).bottom, lessThanOrEqualTo(field.top));
    expect(tester.getRect(find.text('Taken')).top, greaterThan(field.top));
    await tester.enterText(find.byType(TextField), 'new');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    expect(sent, ['new']);
  });

  test('the outline leaves its corner squares out', () {
    final path = PixelBorder.of(
      Colors.white,
    ).getOuterPath(const Rect.fromLTWH(0, 0, 40, 20));

    expect(path.contains(const Offset(1, 1)), isFalse);
    expect(path.contains(const Offset(39, 19)), isFalse);
    expect(path.contains(const Offset(3, 1)), isTrue);
    expect(path.contains(const Offset(1, 3)), isTrue);
  });

  group('segments', () {
    test('the first lights up early, the last only when all are on', () {
      expect(SegmentBar.filledFor(0, 90, 12), 0);
      expect(SegmentBar.filledFor(1, 90, 12), 1);
      expect(SegmentBar.filledFor(45, 90, 12), 6);
      expect(SegmentBar.filledFor(89, 90, 12), 11);
      expect(SegmentBar.filledFor(90, 90, 12), 12);
      expect(SegmentBar.filledFor(0, 0, 0), 0);
    });

    test('a count above the total is refused', () {
      expect(() => SegmentBar.filledFor(3, 2, 12), throwsArgumentError);
      expect(() => SegmentBar.filledFor(-1, 2, 12), throwsArgumentError);
      expect(() => SegmentBar.filledFor(1, 2, 41), throwsArgumentError);
    });

    testWidgets('draws filled and empty ones', (tester) async {
      await show(tester, const SegmentBar(filled: 4, segments: 12));

      int boxes(Color color) => tester
          .widgetList<ColoredBox>(
            find.descendant(
              of: find.byType(SegmentBar),
              matching: find.byType(ColoredBox),
            ),
          )
          .where((box) => box.color == color)
          .length;
      expect(boxes(HudColors.dark.accent), 4);
      expect(boxes(HudColors.dark.faint), 8);
      expect(tester.getSize(find.byType(SegmentBar)), const Size(118, 12));
    });
  });

  testWidgets('a pressed button moves its content down at once', (
    tester,
  ) async {
    await show(
      tester,
      OutlinedButton(onPressed: () {}, child: const Text('Refresh')),
    );
    final label = find.text('Refresh');
    final resting = tester.getTopLeft(label);

    final gesture = await tester.startGesture(tester.getCenter(label));
    await tester.pump();
    expect(tester.getTopLeft(label), resting + const Offset(0, 2));

    await gesture.up();
    await tester.pump();
    expect(tester.getTopLeft(label), resting);
  });

  testWidgets('Tab reaches every control and marks it in accent', (
    tester,
  ) async {
    var pressed = '';
    await show(
      tester,
      Column(
        children: [
          OutlinedButton(
            onPressed: () => pressed = 'button',
            child: const Text('Refresh'),
          ),
          HudChip(label: 'All', count: 3, onPressed: () => pressed = 'chip'),
          HudSwitch(value: false, onChanged: (_) => pressed = 'switch'),
          HudTickBox(
            value: false,
            onChanged: (_) => pressed = 'tick',
            label: 'Mod',
          ),
        ],
      ),
    );
    final controls = {
      'button': find.widgetWithText(OutlinedButton, 'Refresh'),
      'chip': find.byType(HudChip),
      'switch': find.byType(HudSwitch),
      'tick': find.byType(HudTickBox),
    };

    for (final control in controls.entries) {
      expect(
        outlineOf(tester, control.value),
        HudColors.dark.line,
        reason: control.key,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        outlineOf(tester, control.value),
        HudColors.dark.accent,
        reason: control.key,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(pressed, control.key);
    }
  });

  testWidgets('switch and tick box hand back the other state', (tester) async {
    final changes = <bool>[];
    await show(
      tester,
      Column(
        children: [
          HudSwitch(value: true, onChanged: changes.add),
          HudTickBox(value: false, onChanged: changes.add, label: 'Mod'),
          const HudSwitch(value: true, onChanged: null),
        ],
      ),
    );

    await tester.tap(find.byType(HudTickBox));
    await tester.tap(
      find.descendant(
        of: find.byType(HudSwitch).first,
        matching: find.byType(OutlinedButton),
      ),
    );
    await tester.tap(
      find.descendant(
        of: find.byType(HudSwitch).last,
        matching: find.byType(OutlinedButton),
      ),
      warnIfMissed: false,
    );

    expect(changes, [true, false]);
  });

  group('search', () {
    late TextEditingController controller;
    late List<String> typed;
    late int escapes;
    late bool escapeUsed;

    setUp(() {
      controller = TextEditingController();
      typed = [];
      escapes = 0;
      escapeUsed = false;
    });
    tearDown(() => controller.dispose());

    Future<void> showSearch(WidgetTester tester) => show(
      tester,
      HudSearchField(
        controller: controller,
        hint: 'Search characters',
        onChanged: typed.add,
        onEscape: () {
          escapes++;
          return escapeUsed;
        },
      ),
    );

    bool focused(WidgetTester tester) =>
        tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus;

    testWidgets('Ctrl+F jumps into the field and picks what is in it', (
      tester,
    ) async {
      controller.text = 'ellen';
      await showSearch(tester);
      expect(focused(tester), isFalse);

      await ctrlF(tester);

      expect(focused(tester), isTrue);
      expect(controller.selection.textInside(controller.text), 'ellen');
    });

    testWidgets('Esc empties the field once the screen has no use for it', (
      tester,
    ) async {
      await showSearch(tester);
      await tester.enterText(find.byType(TextField), 'ellen');

      escapeUsed = true;
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(controller.text, 'ellen');

      escapeUsed = false;
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(controller.text, isEmpty);
      expect(typed, ['ellen', '']);
      expect(escapes, 2);
    });

    testWidgets('a dialog on top keeps both keys', (tester) async {
      controller.text = 'ellen';
      await showSearch(tester);
      unawaited(
        showDialog<void>(
          context: tester.element(find.byType(HudSearchField)),
          builder: (_) => const AlertDialog(content: Text('dialog')),
        ),
      );
      await tester.pumpAndSettle();

      await ctrlF(tester);
      expect(focused(tester), isFalse);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('dialog'), findsNothing);
      expect(controller.text, 'ellen');
      expect(escapes, 0);
    });
  });
}
