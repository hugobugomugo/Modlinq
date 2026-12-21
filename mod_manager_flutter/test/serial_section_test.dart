import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/services/serial_section.dart';

void main() {
  test('only one holder at a time, the rest wait their turn', () async {
    final section = SerialSection();
    final order = <String>[];

    Future<void> hold(String name, Completer<void> release) async {
      await section.enter();
      order.add('in $name');
      await release.future;
      order.add('out $name');
      section.leave();
    }

    final a = Completer<void>();
    final b = Completer<void>();
    final c = Completer<void>();
    unawaited(hold('a', a));
    unawaited(hold('b', b));
    unawaited(hold('c', c));
    await pumpEventQueue();
    expect(order, ['in a']);

    a.complete();
    await pumpEventQueue();
    expect(order, ['in a', 'out a', 'in b']);

    b.complete();
    c.complete();
    await pumpEventQueue();
    expect(order, ['in a', 'out a', 'in b', 'out b', 'in c', 'out c']);
  });

  test('leaving a section nobody holds is refused', () {
    expect(() => SerialSection().leave(), throwsStateError);
  });
}
