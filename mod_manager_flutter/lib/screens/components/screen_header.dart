import 'package:flutter/material.dart';

import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_theme.dart';

/// Top row of a screen: its name, what is known about it, and what can be
/// done with all of it. The actions take a second line when the window is too
/// narrow for one.
class ScreenHeader extends StatelessWidget {
  final String title;
  final List<Widget> status;
  final List<Widget> actions;

  const ScreenHeader({
    super.key,
    required this.title,
    this.status = const [],
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    if (title.isEmpty) throw ArgumentError.value(title, 'title');
    final heading = HudText.heading.copyWith(
      color: HudColors.of(context).strong,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: hudControlHeight,
            child: Row(
              spacing: 8,
              children: [
                Padding(
                  padding: EdgeInsets.only(right: status.isEmpty ? 0 : 8),
                  child: Text(title, style: heading),
                ),
                ...status,
              ],
            ),
          ),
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
}
