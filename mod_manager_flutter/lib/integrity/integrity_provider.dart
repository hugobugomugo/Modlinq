import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../core/app_version.dart';
import '../games/game_module.dart';
import '../games/game_registry.dart';
import '../packs/pack_installer.dart';
import '../packs/pack_store.dart';
import '../packs/packs_provider.dart';
import '../services/api_service.dart';
import '../services/app_log.dart';
import '../services/config_service.dart';
import '../services/gamebanana_client.dart';
import '../services/platform_service_factory.dart';
import '../services/update_service.dart';
import '../utils/state_providers.dart';
import 'file_scan.dart';
import 'installed_mods_check.dart';
import 'integrity_check.dart';
import 'integrity_finding.dart';
import 'integrity_repair.dart';
import 'library_hashes.dart';
import 'mod_check_input.dart';

class IntegrityState {
  final bool running;

  /// What the running check is busy with. Null until it has begun.
  final IntegrityStage? stage;

  /// What the last check of this session found.
  final IntegrityReport? report;

  /// Why the last check did not run at all.
  final String? error;

  /// Findings of [report] being repaired and the ones that are, by id.
  final Set<String> repairing;
  final Set<String> repaired;

  /// Why a repair failed, by the id of its finding.
  final Map<String, String> repairErrors;

  const IntegrityState({
    this.running = false,
    this.stage,
    this.report,
    this.error,
    this.repairing = const {},
    this.repaired = const {},
    this.repairErrors = const {},
  });

  IntegrityState _repairStarted(String id) {
    if (id.isEmpty) throw ArgumentError.value(id, 'id', 'must not be empty');
    return IntegrityState(
      report: report,
      repairing: {...repairing, id},
      repaired: repaired,
      repairErrors: {...repairErrors}..remove(id),
    );
  }

  IntegrityState _repairEnded(String id, String? problem) {
    if (id.isEmpty) throw ArgumentError.value(id, 'id', 'must not be empty');
    return IntegrityState(
      report: report,
      repairing: {...repairing}..remove(id),
      repaired: {...repaired, if (problem == null) id},
      repairErrors: {...repairErrors, id: ?problem},
    );
  }
}

/// Runs "Check files" for the whole app, so leaving the page does not end a
/// check. Nothing here throws to the UI.
class IntegrityNotifier extends Notifier<IntegrityState> {
  PackCancel? _cancel;

  @override
  IntegrityState build() => const IntegrityState();

  /// Checks everything once. Ignored while a check or a repair runs.
  Future<void> start() async {
    if (!ref.mounted || state.running || state.repairing.isNotEmpty) return;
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

  /// Games the size pass already ran for in this app run.
  final Set<String> _sizePassed = {};

  /// How many installed mods of [module] have files in the game that are not
  /// the size they are in the library. Only for games that get copies, and
  /// only once per game and app run: after that it answers 0.
  Future<int> quickCheck(GameModule module) async {
    if (_sizePassed.length > GameType.values.length) {
      throw StateError('size pass ran for unknown games');
    }
    if (modLayoutOf(module.type) == ModLayout.links) return 0;
    if (!_sizePassed.add(module.key)) return 0;
    try {
      final config = await ref.read(configServiceProvider.future);
      final input = ModCheckInput.read(module.type, config);
      if (input == null) return 0;
      final found = await _sizesInIsolate(input);
      return found.where((finding) => _differs.contains(finding.kind)).length;
    } catch (e, stack) {
      AppLog.error(
        'Comparing installed mods of ${module.key} failed',
        error: e,
        stack: stack,
      );
      return 0;
    }
  }

  static const Set<FindingKind> _differs = {
    FindingKind.gameFilesDiffer,
    FindingKind.partialCopy,
  };

  // Static: an isolate cannot take along what a notifier holds on to.
  static Future<List<IntegrityFinding>> _sizesInIsolate(ModCheckInput input) =>
      Isolate.run(() => checkInstalledMods(input, deep: false));

  /// Runs the safe repairs of [scope], one finding after the other, and
  /// answers how many worked. Whatever overwrites or deletes is left alone.
  Future<int> repairScope(IntegrityScope scope) async {
    final report = state.report;
    if (report == null) return 0;
    var repaired = 0;
    for (final finding in report.findings) {
      if (!ref.mounted || !identical(state.report, report)) break;
      if (finding.scope != scope || state.repaired.contains(finding.id)) {
        continue;
      }
      final action = actionsFor(
        finding,
        appRepairable: report.appRepairable,
      ).firstOrNull;
      if (action == null || !action.safe) continue;
      if (await repair(finding, action)) repaired++;
    }
    return repaired;
  }

  /// Carries out [action] for one finding of the last check. True once done,
  /// else the reason is in [IntegrityState.repairErrors].
  Future<bool> repair(IntegrityFinding finding, FindingAction action) async {
    final report = state.report;
    if (report == null || state.repairing.contains(finding.id)) return false;
    state = state._repairStarted(finding.id);
    String? problem;
    try {
      problem = await _carryOut(finding, action);
    } catch (e, stack) {
      AppLog.error('Repair failed', error: e, stack: stack);
      problem = '$e';
    }
    AppLog.info(
      'File check repair ${action.name}: ${problem ?? 'done'}',
      details: '${finding.gameKey}: ${finding.text}',
    );
    if (ref.mounted && identical(state.report, report)) {
      state = state._repairEnded(finding.id, problem);
    }
    return problem == null;
  }

  Future<String?> _carryOut(
    IntegrityFinding finding,
    FindingAction action,
  ) async {
    if (action == FindingAction.repairPack) return _repairPack(finding.gameKey);
    final repairer = await openRepairer();
    return repairer.run(finding, action);
  }

  /// Fetches a pack again with the download the Games panel runs, so it shows
  /// there and can be cancelled.
  Future<String?> _repairPack(String? key) async {
    if (key == null) throw ArgumentError.value(key, 'key', 'not a pack');
    await ref.read(packsProvider.notifier).install(key);
    if (!ref.mounted) throw StateError('integrity state is gone');
    final packs = ref.read(packsProvider);
    final job = packs.jobs[key];
    if (job != null && job.running) return 'Already being downloaded';
    final isOk = packs.statuses[key]?.state == PackState.ok;
    return job?.error ?? (isOk ? null : 'The download was cancelled');
  }

  /// Everything one repair works with. Tests hand in their own.
  @protected
  Future<IntegrityRepairer> openRepairer() async {
    final config = await ApiService.getConfigService();
    final linkedMods = await ApiService.getModManagerService();
    if (!ref.mounted) throw StateError('integrity state is gone');
    return IntegrityRepairer(
      config: config,
      hashes: _hashesOf(config),
      platform: PlatformServiceFactory.getInstance(),
      linkedMods: linkedMods,
      client: GameBananaClient(),
      queue: ref.read(marketplaceQueueProvider),
    );
  }

  static LibraryHashStore _hashesOf(ConfigService config) =>
      config.libraryHashes ?? LibraryHashStore(LibraryHashStore.defaultRoot());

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
      hashes: _hashesOf(config),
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
