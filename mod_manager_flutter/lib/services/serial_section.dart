import 'dart:async';

/// Lets one caller through at a time. A caller that finds it held waits
/// until the holder leaves, then tries again.
class SerialSection {
  Completer<void>? _held;

  /// Most times one caller waits behind others. Far above any real queue,
  /// so reaching it means a holder never left.
  static const int maxWaits = 10000;

  Future<void> enter() async {
    for (var i = 0; i < maxWaits; i++) {
      final held = _held;
      if (held == null) {
        _held = Completer<void>();
        return;
      }
      await held.future;
    }
    throw StateError('serial section was never left');
  }

  void leave() {
    final held = _held;
    if (held == null) throw StateError('left a serial section nobody holds');
    _held = null;
    held.complete();
  }
}
