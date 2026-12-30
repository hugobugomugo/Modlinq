import 'dart:async';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../l10n/app_localizations.dart';
import '../services/app_log.dart';
import '../services/instance_lock.dart';
import '../theme/hud_theme.dart';
import '../theme/hud_widgets.dart';
import 'components/title_bar.dart';

/// Shows [child] once this is the only Modlinq, and says so until then.
/// Nothing of [child] is built before, so it reads settings nobody else
/// is about to change.
class InstanceGate extends StatefulWidget {
  final Widget child;

  /// Where the lock is, the app's data folder if not given.
  final String? directory;

  const InstanceGate({super.key, required this.child, this.directory});

  @override
  State<InstanceGate> createState() => _InstanceGateState();
}

class _InstanceGateState extends State<InstanceGate> {
  late bool _alone;

  @override
  void initState() {
    super.initState();
    _alone = InstanceLock.acquire(directory: widget.directory);
    if (!_alone) AppLog.warn('Another Modlinq is running');
  }

  void _tryAgain() {
    final alone = InstanceLock.acquire(directory: widget.directory);
    if (alone) setState(() => _alone = true);
  }

  @override
  Widget build(BuildContext context) {
    if (_alone) return widget.child;
    return MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      debugShowCheckedModeBanner: false,
      theme: hudTheme(Brightness.light),
      darkTheme: hudTheme(Brightness.dark),
      home: Builder(builder: _notice),
    );
  }

  Widget _notice(BuildContext context) {
    final loc = context.loc;
    return Scaffold(
      body: Column(
        children: [
          const TitleBar(),
          Expanded(
            child: HudNotice(
              title: loc.t('instance.title'),
              text: loc.t('instance.text'),
              actions: [
                FilledButton(
                  onPressed: _tryAgain,
                  child: Text(loc.t('instance.retry')),
                ),
                OutlinedButton(
                  onPressed: () => unawaited(windowManager.close()),
                  child: Text(loc.t('instance.quit')),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
