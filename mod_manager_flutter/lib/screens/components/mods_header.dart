import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_theme.dart';
import '../../theme/hud_widgets.dart';

/// Top row of the mods screen: how many of the listed mods are on, and what
/// can be done with all of them. The actions take a second line when the
/// window is too narrow for one.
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: hudControlHeight, child: _counter(context)),
          const SizedBox(width: 16),
          Expanded(
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 10,
              runSpacing: 8,
              children: actions,
            ),
          ),
        ],
      ),
    );
  }

  Widget _counter(BuildContext context) {
    final loc = context.loc;
    return Row(
      children: [
        Text(
          loc.t('navigation.mods'),
          style: HudText.heading.copyWith(color: HudColors.of(context).strong),
        ),
        if (total > 0) ...[
          const SizedBox(width: 16),
          SegmentBar(
            filled: SegmentBar.filledFor(active, total, _segments),
            segments: _segments,
          ),
          const SizedBox(width: 8),
          HudLabel(
            loc.t(
              'mods.headers.on',
              params: {'active': '$active', 'total': '$total'},
            ),
          ),
        ],
      ],
    );
  }
}
