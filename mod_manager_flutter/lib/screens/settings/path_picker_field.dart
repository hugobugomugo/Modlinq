import 'package:flutter/material.dart';

import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';

/// A labelled path text field with a Browse button.
class PathPickerField extends StatelessWidget {
  final String label;
  final String hint;
  final TextEditingController controller;
  final VoidCallback onBrowse;
  final String browseLabel;

  const PathPickerField({
    super.key,
    required this.label,
    required this.hint,
    required this.controller,
    required this.onBrowse,
    required this.browseLabel,
  });

  @override
  Widget build(BuildContext context) {
    if (label.trim().isEmpty) throw ArgumentError.value(label, 'label', 'must not be empty');
    if (browseLabel.trim().isEmpty) {
      throw ArgumentError.value(browseLabel, 'browseLabel', 'must not be empty');
    }
    final colors = HudColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: HudText.small.copyWith(color: colors.muted)),
        const SizedBox(height: 4),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                decoration: InputDecoration(
                  hintText: hint,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                ),
                style: HudText.mono.copyWith(color: colors.text),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(onPressed: onBrowse, child: Text(browseLabel)),
          ],
        ),
      ],
    );
  }
}
