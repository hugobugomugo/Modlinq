import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/screens/components/mode_toggle_widget.dart';
import 'package:modlinq/utils/state_providers.dart';

void main() {
  testWidgets('a click beside the label still switches the mode', (tester) async {
    final controller = AnimationController(
      vsync: tester,
      duration: const Duration(milliseconds: 10),
    );
    addTearDown(controller.dispose);
    final picked = <ActivationMode>[];

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: ModeToggleWidget(
                modeToggleAnimationController: controller,
                modeToggleAnimation: controller,
                activationMode: ActivationMode.single,
                onModeChanged: picked.add,
              ),
            ),
          ),
        ),
      ),
    );

    final label = tester.getRect(find.text('Multi'));
    await tester.tapAt(Offset(label.center.dx, label.top - 6));
    await tester.tapAt(Offset(label.center.dx, label.bottom + 6));
    await tester.pumpAndSettle();

    expect(picked, [ActivationMode.multi, ActivationMode.multi]);
  });
}
