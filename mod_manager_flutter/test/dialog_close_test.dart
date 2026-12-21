import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/utils/dialog_close.dart';

void main() {
  testWidgets('closing a dialog twice leaves the page under it', (
    tester,
  ) async {
    late BuildContext pageContext;
    late BuildContext dialogContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            pageContext = context;
            return const Scaffold(body: Text('page'));
          },
        ),
      ),
    );

    unawaited(
      showDialog<void>(
        context: pageContext,
        builder: (context) {
          dialogContext = context;
          return const AlertDialog(content: Text('dialog'));
        },
      ),
    );
    await tester.pumpAndSettle();

    final nav = Navigator.of(dialogContext);
    final route = ModalRoute.of(dialogContext);
    expect(closeIfCurrent(nav, route), isTrue);
    expect(closeIfCurrent(nav, route), isFalse);
    await tester.pumpAndSettle();

    expect(find.text('dialog'), findsNothing);
    expect(find.text('page'), findsOneWidget);
  });

  testWidgets('a missing route closes nothing', (tester) async {
    late BuildContext pageContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            pageContext = context;
            return const Text('page');
          },
        ),
      ),
    );

    expect(closeIfCurrent(Navigator.of(pageContext), null), isFalse);
    await tester.pumpAndSettle();
    expect(find.text('page'), findsOneWidget);
  });
}
