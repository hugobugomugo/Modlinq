import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../core/app_version.dart';
import '../games/game_registry.dart';
import '../packs/pack_installer.dart';
import '../packs/pack_store.dart';
import '../services/api_service.dart';
import '../services/app_log.dart';
import '../services/update_service.dart';
import 'integrity_check.dart';
import 'library_hashes.dart';

class IntegrityState {
  final bool running;

  /// What the running check is busy with. Null until it has begun.
  final IntegrityStage? stage;

  /// What the last check of this session found.
  final IntegrityReport? report;

  /// Why the last check did not run at all.
  final String? error;

  const IntegrityState({
    this.running = false,
    this.stage,
    this.report,
    this.error,
  });
}

/// Runs "Check files" for the whole app, so leaving the page does not end a
/// check. Nothing here throws to the UI.
class IntegrityNotifier extends Notifier<IntegrityState> {
  PackCancel? _cancel;

  @override
  IntegrityState build() => const IntegrityState();

  /// Checks everything once. Ignored while a check runs.
  Future<void> start() async {
    if (!ref.mounted || state.running) return;
    final cancel = PackCancel();
    _cancel = cancel;
    state = const IntegrityState(running: true);

    final port = ReceivePort();
    final stages = port.listen((message) {
      if (message is! IntegrityStage || !ref.mounted) return;
      state = IntegrityState(running: true, stage: message);
    });
    IntegrityState result;
    try {
      final check = await openCheck();
      final report = await check.run(cancel: cancel, progress: port.sendPort);
      result = IntegrityState(report: report);
    } catch (e, stack) {
      AppLog.error('Checking files failed', error: e, stack: stack);
      result = IntegrityState(error: '$e');
    }
    // No stage may come in after the result.
    await stages.cancel();
    port.close();
    _cancel = null;
    if (ref.mounted) state = result;
  }

  /// Stops the running check, which then shows what it found so far.
  void cancel() => _cancel?.cancel();

  /// Everything one check works on. Tests hand in their own.
  @protected
  Future<IntegrityCheck> openCheck() async {
    final config = await ApiService.getConfigService();
    final installKind = await UpdateService.detectInstallKind();
    if (!ref.mounted) throw StateError('integrity state is gone');
    return IntegrityCheck(
      config: config,
      games: GameRegistry.installed(config),
      packs: PackStore(PackStore.defaultRoot()),
      hashes:
          config.libraryHashes ??
          LibraryHashStore(LibraryHashStore.defaultRoot()),
      installDir: UpdateService.installDir().path,
      appVersion: appVersion,
      installKind: installKind,
      lastCheckFile: lastCheckPath(),
      client: http.Client(),
    );
  }
}

final integrityProvider = NotifierProvider<IntegrityNotifier, IntegrityState>(
  IntegrityNotifier.new,
);
