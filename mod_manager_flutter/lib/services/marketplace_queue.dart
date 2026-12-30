import 'dart:async';

import 'package:flutter/foundation.dart';

import '../packs/pack_installer.dart';
import 'app_log.dart';
import 'gamebanana_client.dart';

enum MarketplaceJobStatus { queued, running, done, failed }

/// Stops one running marketplace job.
///
/// The job seals it right before it touches the library. From there it runs
/// to its end, because half a mod there is worse than one nobody wants.
class MarketplaceCancel extends PackCancel {
  bool _sealed = false;

  bool get isSealed => _sealed;

  /// Throws when the cancel came first.
  void seal() {
    if (isCancelled) throw StateError('Install cancelled');
    _sealed = true;
  }

  @override
  void cancel() {
    if (_sealed) return;
    super.cancel();
  }
}

/// One marketplace download, from click to installed mod.
@immutable
class MarketplaceJob {
  final GameBananaMod mod;

  /// The archive to install. Picked before queueing, so a file GameBanana
  /// flagged is confirmed while the user is still looking at the card.
  final GameBananaFile file;

  /// Game key the mod is being installed for. A job started for one game must
  /// not be reported as installed for another.
  final String gameKey;

  final MarketplaceJobStatus status;

  /// 0..1 while downloading, null when the size is unknown.
  final double? progress;

  final String? error;

  /// Name the mod ended up with in the library, once installed.
  final String? installedAs;

  /// Library name of the mod this job updates in place; null for a fresh
  /// install.
  final String? replaces;

  /// Set while the job runs. Never stored.
  final MarketplaceCancel? cancel;

  const MarketplaceJob({
    required this.mod,
    required this.file,
    required this.gameKey,
    this.status = MarketplaceJobStatus.queued,
    this.progress,
    this.error,
    this.installedAs,
    this.replaces,
    this.cancel,
  });

  bool get isFinished =>
      status == MarketplaceJobStatus.done ||
      status == MarketplaceJobStatus.failed;

  /// The job as it is written to disk, so an install interrupted by closing
  /// the app can be offered again on the next start. Progress is not kept:
  /// a resumed job starts its download over.
  Map<String, dynamic> toStored() => {
    'mod': mod.toStored(),
    'file': file.toStored(),
    'gameKey': gameKey,
    'replaces': replaces,
  };

  static MarketplaceJob fromStored(Map<String, dynamic> json) => MarketplaceJob(
    mod: GameBananaMod.fromStored(json['mod'] as Map<String, dynamic>),
    file: GameBananaFile.fromStored(json['file'] as Map<String, dynamic>),
    gameKey: (json['gameKey'] ?? '') as String,
    replaces: json['replaces'] as String?,
  );

  MarketplaceJob copyWith({
    MarketplaceJobStatus? status,
    double? progress,
    String? error,
    String? installedAs,
    MarketplaceCancel? cancel,
  }) => MarketplaceJob(
    mod: mod,
    file: file,
    gameKey: gameKey,
    status: status ?? this.status,
    progress: progress ?? this.progress,
    error: error ?? this.error,
    installedAs: installedAs ?? this.installedAs,
    replaces: replaces,
    cancel: cancel ?? this.cancel,
  );
}

/// Does the actual work for one job and returns the installed mod's name.
typedef MarketplaceWorker =
    Future<String> Function(
      MarketplaceJob job,
      void Function(double progress) onProgress,
    );

/// Runs marketplace installs one after another.
///
/// Clicking install on a second mod while the first is still downloading used
/// to be impossible; now it queues. A few jobs run side by side: one
/// GameBanana download reached only 0.4 to 3 MB/s, far below a home line.
/// The unpack step behind each download stays one at a time, see
/// [MarketplaceInstaller].
class MarketplaceQueue extends ValueNotifier<List<MarketplaceJob>> {
  final MarketplaceWorker worker;

  /// Jobs that run at once.
  static const int maxParallel = 3;

  int _workers = 0;

  /// Most jobs one drain works through. Far above any real session, so
  /// reaching it means a job never left the queued state.
  static const int maxJobsPerDrain = 10000;

  MarketplaceQueue({required this.worker}) : super(const []);

  /// Jobs that are queued or running, oldest first.
  List<MarketplaceJob> get pending =>
      value.where((job) => !job.isFinished).toList();

  MarketplaceJob? jobFor(int modId, String gameKey) {
    for (final job in value) {
      if (job.mod.id == modId && job.gameKey == gameKey) return job;
    }
    return null;
  }

  /// Adds a job unless the same mod is already queued or running.
  bool enqueue(
    GameBananaMod mod,
    GameBananaFile file,
    String gameKey, {
    String? replaces,
  }) {
    final existing = jobFor(mod.id, gameKey);
    if (existing != null && !existing.isFinished) return false;

    value = [
      ...value.where(
        (job) => !(job.mod.id == mod.id && job.gameKey == gameKey),
      ),
      MarketplaceJob(
        mod: mod,
        file: file,
        gameKey: gameKey,
        replaces: replaces,
      ),
    ];

    unawaited(_drain());
    return true;
  }

  /// Puts interrupted jobs back in the queue and starts working through them.
  ///
  /// Used on start-up, after the user says yes to picking up where the app
  /// left off. Jobs already in the queue for the same mod and game win, so
  /// this can never duplicate a download.
  void restore(List<MarketplaceJob> jobs) {
    final fresh = jobs.where((job) {
      final existing = jobFor(job.mod.id, job.gameKey);
      return existing == null || existing.isFinished;
    }).toList();

    if (fresh.isEmpty) return;

    value = [
      ...value.where(
        (job) => !fresh.any(
          (restored) =>
              restored.mod.id == job.mod.id && restored.gameKey == job.gameKey,
        ),
      ),
      ...fresh,
    ];

    unawaited(_drain());
  }

  /// Forgets finished jobs, so the list does not grow for a whole session.
  void clearFinished() =>
      value = value.where((job) => !job.isFinished).toList();

  /// Forgets every job that has not started.
  void clearWaiting() => value = value
      .where((job) => job.status != MarketplaceJobStatus.queued)
      .toList();

  /// Takes the job of [modId] out of the list, and so out of what the next
  /// start offers to resume. A running one stops downloading or unpacking.
  ///
  /// False when there is no such job, or when it is already moving into the
  /// library: that one finishes.
  bool remove(int modId, String gameKey) {
    final job = jobFor(modId, gameKey);
    if (job == null) return false;

    if (job.status == MarketplaceJobStatus.running) {
      final cancel = job.cancel;
      if (cancel == null || cancel.isSealed) return false;
      AppLog.info('Cancelled "${job.mod.name}"');
      cancel.cancel();
    }
    value = value.where((other) => !identical(other, job)).toList();
    return true;
  }

  /// Starts workers until [maxParallel] run. Each takes queued jobs, oldest
  /// first, until none is left.
  Future<void> _drain() async {
    final spare = maxParallel - _workers;
    if (spare <= 0) return;

    final workers = <Future<void>>[];
    for (var i = 0; i < spare; i++) {
      workers.add(_work());
    }
    await Future.wait(workers);
  }

  Future<void> _work() async {
    _workers++;
    try {
      for (var i = 0; i < maxJobsPerDrain; i++) {
        final next = value.firstWhere(
          (job) => job.status == MarketplaceJobStatus.queued,
          orElse: () => _noJob,
        );
        if (identical(next, _noJob)) return;

        // _run marks the job running before its first await, so the next
        // worker can never pick the same one.
        await _run(next);
      }
      AppLog.error('MarketplaceQueue: stopped after $maxJobsPerDrain jobs');
    } finally {
      _workers--;
    }
  }

  Future<void> _run(MarketplaceJob queued) async {
    final cancel = MarketplaceCancel();
    final job = queued.copyWith(
      status: MarketplaceJobStatus.running,
      cancel: cancel,
    );
    _update(queued, job);

    // The download arrives in ~8 KB chunks, so a 200 MB archive reports
    // progress around 25,000 times. Every report used to rebuild the whole
    // marketplace grid, which ate the main isolate and starved the socket
    // that was feeding it. Whole percent steps are all the UI can show.
    var lastPercent = -1;

    try {
      final name = await worker(job, (progress) {
        // Its mod may be queued again by now, and that job is not this one.
        if (cancel.isCancelled) return;
        final percent = (progress * 100).floor();
        if (percent == lastPercent) return;
        lastPercent = percent;

        final current = jobFor(job.mod.id, job.gameKey);
        if (current == null) return;
        _update(current, current.copyWith(progress: progress));
      });

      if (cancel.isCancelled) return;
      final current = jobFor(job.mod.id, job.gameKey) ?? job;
      _update(
        current,
        current.copyWith(status: MarketplaceJobStatus.done, installedAs: name),
      );
    } catch (e) {
      if (cancel.isCancelled) return;
      final current = jobFor(job.mod.id, job.gameKey) ?? job;
      _update(
        current,
        current.copyWith(
          status: MarketplaceJobStatus.failed,
          error: e is StateError ? e.message : '$e',
        ),
      );
    }
  }

  void _update(MarketplaceJob previous, MarketplaceJob next) {
    value = [
      for (final job in value)
        if (job.mod.id == previous.mod.id && job.gameKey == previous.gameKey)
          next
        else
          job,
    ];
  }

  static const MarketplaceJob _noJob = MarketplaceJob(
    mod: GameBananaMod(
      id: -1,
      name: '',
      author: '',
      profileUrl: '',
      hasFiles: false,
    ),
    file: GameBananaFile(name: '', size: 0, downloadUrl: ''),
    gameKey: '',
  );
}
