import 'package:flutter/material.dart';
import '../../models/keybind_info.dart';

class KeybindsBadge extends StatelessWidget {
  final CharacterKeybinds? keybinds;
  final double scaleFactor;
  final VoidCallback? onTap;

  const KeybindsBadge({
    super.key,
    required this.keybinds,
    this.scaleFactor = 1.0,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (keybinds == null || keybinds!.keybinds.isEmpty) {
      return const SizedBox.shrink();
    }

    final keybindCount = keybinds!.keybinds.fold<int>(
      0,
      (sum, kb) => sum + kb.keys.length,
    );

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12 * scaleFactor),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: 8 * scaleFactor,
          vertical: 4 * scaleFactor,
        ),
        decoration: BoxDecoration(
          color: const Color(0xFF6366F1).withValues(alpha: 0.2),
          borderRadius: BorderRadius.circular(12 * scaleFactor),
          border: Border.all(
            color: const Color(0xFF6366F1).withValues(alpha: 0.5),
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.keyboard,
              size: 14 * scaleFactor,
              color: const Color(0xFF6366F1),
            ),
            SizedBox(width: 4 * scaleFactor),
            Text(
              '$keybindCount',
              style: TextStyle(
                color: const Color(0xFF6366F1),
                fontSize: 12 * scaleFactor,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
