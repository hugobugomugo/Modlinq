import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/hud_widgets.dart';
import 'screen_header.dart';

/// Top row of the mods screen: how many of the listed mods are on, and what
/// can be done with all of them.
class ModsHeader extends StatelessWidget {
  final int active;
  final int total;
  final List<Widget> actions;

  const ModsHeader({
    super.key,
    this.active = 0,
    this.total = 0,
    this.actions = const [],
  });

  static const int _segments = 12;

  @override
  Widget build(BuildContext context) {
    if (active < 0 || active > total) {
      throw StateError('$active of $total mods on');
    }
    final loc = context.loc;
    return ScreenHeader(
      title: loc.t('navigation.mods'),
      status: [
        if (total > 0) ...[
          SegmentBar(
            filled: SegmentBar.filledFor(active, total, _segments),
            segments: _segments,
          ),
          HudLabel(
            loc.t(
              'mods.headers.on',
              params: {'active': '$active', 'total': '$total'},
            ),
          ),
        ],
      ],
      actions: actions,
    );
  }
}
