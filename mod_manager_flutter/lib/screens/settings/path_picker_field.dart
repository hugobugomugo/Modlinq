import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../utils/state_providers.dart';

/// A labelled path text field with a Browse button.
class PathPickerField extends ConsumerWidget {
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
  Widget build(BuildContext context, WidgetRef ref) {
    if (label.trim().isEmpty) throw ArgumentError.value(label, 'label', 'must not be empty');
    if (browseLabel.trim().isEmpty) {
      throw ArgumentError.value(browseLabel, 'browseLabel', 'must not be empty');
    }
    final isDarkMode = ref.watch(isDarkModeProvider);
    final edge = BorderSide(
      color: isDarkMode ? Colors.white.withValues(alpha: 0.1) : Colors.black.withValues(alpha: 0.1),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Colors.grey[600]),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                decoration: InputDecoration(
                  hintText: hint,
                  hintStyle: TextStyle(fontSize: 13, color: Colors.grey[500]),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: edge),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: edge,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: const BorderSide(color: Color(0xFF0EA5E9)),
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  isDense: true,
                ),
                style: const TextStyle(fontSize: 13),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: onBrowse,
              icon: const Icon(Icons.folder_outlined, size: 18),
              label: Text(browseLabel),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
