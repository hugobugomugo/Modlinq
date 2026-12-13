import 'dart:convert';

import 'app_log.dart';
import 'config_service.dart';
import 'marketplace_queue.dart';

/// Keeps the unfinished part of the download queue across a restart.
///
/// Closing the app during a 200 MB download used to throw the queue away
/// without a word. The jobs are written as they change, read back on the next
/// start and offered to the user, who decides whether to pick them up.
///
/// Only queued and running jobs are stored, and no progress with them: a
/// resumed job downloads from the beginning, because the partial file lives in
/// a temp folder the installer deletes.
class MarketplaceQueueStore {
  final ConfigService config;

  MarketplaceQueueStore(this.config);

  /// Mod id and game of everything stored, used to skip pointless writes.
  static String signatureOf(List<MarketplaceJob> jobs) =>
      jobs.map((job) => '${job.gameKey}/${job.mod.id}').join(',');

  List<MarketplaceJob> read() {
    final stored = config.interruptedInstalls;
    final jobs = <MarketplaceJob>[];

    for (final entry in stored) {
      try {
        jobs.add(
          MarketplaceJob.fromStored(jsonDecode(entry) as Map<String, dynamic>),
        );
      } catch (e) {
        // A half-written or outdated entry is not worth blocking start-up.
        AppLog.warn('Dropping an unreadable queue entry', details: '$e');
      }
    }

    return jobs;
  }

  Future<void> write(List<MarketplaceJob> jobs) => config.setInterruptedInstalls(
    jobs.map((job) => jsonEncode(job.toStored())).toList(),
  );

  Future<void> clear() => config.setInterruptedInstalls(const []);
}
