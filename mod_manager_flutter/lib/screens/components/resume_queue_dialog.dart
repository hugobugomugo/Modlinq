import 'package:flutter/material.dart';

import '../../services/marketplace_queue.dart';
import '../../services/marketplace_queue_store.dart';
import '../../theme/hud_text.dart';
import '../settings/settings_widgets.dart';

/// Offers the downloads that were still running when the app was closed.
///
/// Deliberately a question rather than an automatic resume: the user may have
/// closed the app *because* a 200 MB download was eating the line, and a
/// restart that quietly starts it again would be the opposite of helpful.
class ResumeQueueDialog extends StatelessWidget {
  final List<MarketplaceJob> jobs;

  const ResumeQueueDialog({super.key, required this.jobs});

  /// Shows the question when something was left over, and acts on the answer.
  ///
  /// Either way the stored list is cleared: resumed jobs are written back by
  /// the queue itself, and a declined one is not worth asking about twice.
  static Future<void> maybeShow(
    BuildContext context, {
    required MarketplaceQueueStore store,
    required MarketplaceQueue queue,
  }) async {
    final jobs = store.read();
    if (jobs.isEmpty) return;

    if (!context.mounted) return;
    final resume = await showDialog<bool>(
      context: context,
      // A click next to it would throw the downloads away.
      barrierDismissible: false,
      builder: (context) => ResumeQueueDialog(jobs: jobs),
    );

    await store.clear();
    if (resume == true) queue.restore(jobs);
  }

  @override
  Widget build(BuildContext context) {
    // Enough to recognise what is waiting without turning the dialog into a
    // list view; the queue window shows the rest once they are running.
    final shown = jobs.take(4).toList();
    final rest = jobs.length - shown.length;

    return AlertDialog(
      title: Text(
        jobs.length == 1
            ? 'Resume the interrupted download?'
            : 'Resume ${jobs.length} interrupted downloads?',
      ),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'These were still downloading when Modlinq closed. '
              'They start over from the beginning.',
            ),
            const SizedBox(height: 12),
            for (final job in shown)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  job.mod.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: HudText.title,
                ),
              ),
            if (rest > 0) SettingNote('and $rest more'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Discard'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Resume'),
        ),
      ],
    );
  }
}
