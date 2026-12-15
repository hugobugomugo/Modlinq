import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../utils/state_providers.dart';

/// Most characters a piece of settings copy may hold.
const int _maxCopy = 2000;

void _checkCopy(String text, String name) {
  if (text.trim().isEmpty) throw ArgumentError.value(text, name, 'must not be empty');
  if (text.length > _maxCopy) throw ArgumentError.value(text.length, name, 'too long');
}

/// Heading above a group of settings.
class SettingsSectionTitle extends StatelessWidget {
  final String title;

  const SettingsSectionTitle(this.title, {super.key});

  @override
  Widget build(BuildContext context) {
    _checkCopy(title, 'title');
    if (title.contains('\n')) throw ArgumentError.value(title, 'title', 'one line only');
    return Text(
      title,
      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, letterSpacing: 0.5),
    );
  }
}

/// Small grey explanation under a setting.
class SettingNote extends StatelessWidget {
  final String text;

  const SettingNote(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    _checkCopy(text, 'text');
    if (!context.mounted) throw StateError('note built without a context');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text(text, style: TextStyle(fontSize: 12, color: Colors.grey[600], height: 1.4)),
    );
  }
}

/// A labelled row with a control at its end, such as a switch.
class SettingRow extends ConsumerWidget {
  final String label;
  final Widget trailing;

  const SettingRow({super.key, required this.label, required this.trailing});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    _checkCopy(label, 'label');
    if (label.contains('\n')) throw ArgumentError.value(label, 'label', 'one line only');
    final isDarkMode = ref.watch(isDarkModeProvider);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isDarkMode
              ? Colors.white.withValues(alpha: 0.1)
              : Colors.black.withValues(alpha: 0.05),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
          trailing,
        ],
      ),
    );
  }
}

/// Framed block for one feature: header, description and actions.
class FeatureCard extends ConsumerWidget {
  final List<Widget> children;

  const FeatureCard({super.key, required this.children});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (children.isEmpty) throw ArgumentError.value(children, 'children', 'must not be empty');
    if (children.length > 64) throw ArgumentError.value(children.length, 'children', 'too many');
    final isDarkMode = ref.watch(isDarkModeProvider);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDarkMode ? Colors.grey[850] : Colors.grey[50],
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: isDarkMode ? Colors.grey[700]! : Colors.grey[200]!),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
    );
  }
}

/// Icon tile and title at the top of a [FeatureCard].
class FeatureHeader extends ConsumerWidget {
  final IconData icon;
  final List<Color> gradient;
  final String title;

  const FeatureHeader({super.key, required this.icon, required this.gradient, required this.title});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    _checkCopy(title, 'title');
    if (gradient.length < 2) throw ArgumentError.value(gradient, 'gradient', 'needs two colors');
    final isDarkMode = ref.watch(isDarkModeProvider);

    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: gradient),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: Colors.white, size: 20),
        ),
        const SizedBox(width: 12),
        Text(
          title,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: isDarkMode ? Colors.white : Colors.black87,
          ),
        ),
      ],
    );
  }
}

/// Body text of a [FeatureCard].
class FeatureDescription extends StatelessWidget {
  final String text;

  const FeatureDescription(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    _checkCopy(text, 'text');
    if (!context.mounted) throw StateError('description built without a context');
    return Text(text, style: TextStyle(fontSize: 14, color: Colors.grey[600], height: 1.5));
  }
}

/// One line of a requirements list: a status glyph and what it means.
class RequirementRow extends StatelessWidget {
  final String icon;
  final String text;
  final Color color;

  const RequirementRow({super.key, required this.icon, required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    _checkCopy(icon, 'icon');
    _checkCopy(text, 'text');
    return Row(
      children: [
        Container(
          width: 20,
          alignment: Alignment.center,
          child: Text(
            icon,
            style: TextStyle(color: color, fontSize: 16, fontWeight: FontWeight.bold),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 13, color: Colors.grey[600])),
        ),
      ],
    );
  }
}

/// The full-width Save button under a page's paths.
class SettingsSaveButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final String label;

  const SettingsSaveButton({super.key, required this.onPressed, required this.label});

  @override
  Widget build(BuildContext context) {
    _checkCopy(label, 'label');
    if (label.contains('\n')) throw ArgumentError.value(label, 'label', 'one line only');
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.save_outlined, size: 18),
        label: Text(label),
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF0EA5E9),
          padding: const EdgeInsets.symmetric(vertical: 16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    );
  }
}
