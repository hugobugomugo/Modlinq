import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/app_log.dart';
import '../services/config_service.dart';
import '../services/gamebanana_client.dart';
import '../services/marketplace_queue.dart';
import '../services/mod_updates.dart';
import 'state_providers.dart';

/// What asks GameBanana. Tests override it, so they never touch the network.
final modUpdateCheckProvider = Provider<ModUpdateCheck>((ref) => const ModUpdateCheck());

/// Newer uploads of the selected game's marketplace mods, by library name.
///
/// Holds what the last check found, also right after a start. An entry goes
/// once its mod is updated or deleted.
final modUpdatesProvider = AsyncNotifierProvider<ModUpdatesNotifier, Map<String, ModUpdate>>(
  ModUpdatesNotifier.new,
);

class ModUpdatesNotifier extends AsyncNotifier<Map<String, ModUpdate>> {
  static const Duration _checkEvery = Duration(hours: 1);

  /// Checks under way by game: the user can switch games during one.
  final Map<String, Future<bool>> _running = {};

  @override
  Future<Map<String, ModUpdate>> build() async {
    final gameKey = ref.watch(selectedGameProvider).key;
    // The mods screen sets the list anew after a rename or a delete.
    ref.listen(charactersProvider, (_, _) => ref.invalidateSelf());
    _followQueue(ref.watch(marketplaceQueueProvider));

    final config = await ref.watch(configServiceProvider.future);
    return ModUpdateRecord.read(
      config,
      gameKey,
    ).updatesFor(ModUpdateCheck.installedIn(config, gameKey));
  }

  /// Reads the records again when an install finishes. The queue also
  /// notifies for every percent of a download.
  void _followQueue(MarketplaceQueue queue) {
    int done() => queue.value.where((job) => job.status == MarketplaceJobStatus.done).length;
    var seen = done();
    void onChange() {
      final now = done();
      if (now == seen) return;
      seen = now;
      ref.invalidateSelf();
    }

    queue.addListener(onChange);
    ref.onDispose(() => queue.removeListener(onChange));
  }

  /// Asks GameBanana about the selected game's mods, unless it did within the
  /// last hour or [force] says to ask anyway. Cheap to call on every visit.
  ///
  /// False when there was no answer. What was known before stays then.
  Future<bool> check({bool force = false}) async {
    final gameKey = ref.read(selectedGameProvider).key;
    final running = _running[gameKey];
    if (running != null) return running;
    try {
      return await (_running[gameKey] = _check(gameKey, force));
    } finally {
      final _ = _running.remove(gameKey);
    }
  }

  Future<bool> _check(String gameKey, bool force) async {
    try {
      final config = await ref.read(configServiceProvider.future);
      final last = ModUpdateRecord.read(config, gameKey);
      final mods = ModUpdateCheck.installedIn(config, gameKey);
      if (mods.isEmpty || (!force && !_isDue(last.checkedAt))) return true;

      final answer = await ref.read(modUpdateCheckProvider).run(mods);
      return await _keep(config, gameKey, answer, mods);
    } catch (e) {
      AppLog.error('Update check of $gameKey failed', error: e);
      return false;
    }
  }

  /// A time ahead of now means the clock was set back since.
  static bool _isDue(DateTime? checkedAt) {
    if (checkedAt == null) return true;
    final age = DateTime.now().difference(checkedAt);
    return age.isNegative || age >= _checkEvery;
  }

  Future<bool> _keep(
    ConfigService config,
    String gameKey,
    ModUpdateAnswer answer,
    List<InstalledMod> mods,
  ) async {
    final last = ModUpdateRecord.read(config, gameKey);
    final record = last.updatedWith(answer, mods, DateTime.now());
    final saved = await record.write(config, gameKey);
    AppLog.info(
      answer.reached
          ? 'Update check of $gameKey: ${record.files.length} with newer files'
          : 'Update check of $gameKey stopped, GameBanana is out of reach',
      details: answer.problems.join('\n'),
    );
    if (ref.mounted) ref.invalidateSelf();
    return saved && answer.reached;
  }

  /// Queues the update of library mod [name], from [file] when the user
  /// picked one. False when there is no update or it is queued already.
  bool install(String name, {GameBananaFile? file}) {
    final update = state.value?[name];
    if (update == null) return false;
    return ref
        .read(marketplaceQueueProvider)
        .enqueue(
          update.mod,
          file ?? update.newest,
          ref.read(selectedGameProvider).key,
          replaces: name,
        );
  }
}
