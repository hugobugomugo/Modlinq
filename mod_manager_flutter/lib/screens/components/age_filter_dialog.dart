import 'package:flutter/material.dart';

import '../../theme/hud_widgets.dart';
import '../../utils/mod_age.dart';

/// What was picked: an age, or null for mods of any age.
typedef AgeChoice = ({ModAge? age});

/// Asks how old the mods of the marketplace may be.
class AgeFilterDialog extends StatefulWidget {
  final ModAge? current;

  const AgeFilterDialog({super.key, required this.current});

  @override
  State<AgeFilterDialog> createState() => _AgeFilterDialogState();
}

class _AgeFilterDialogState extends State<AgeFilterDialog> {
  late final TextEditingController _count = TextEditingController(
    text: '${widget.current?.count ?? 1}',
  );
  late AgeUnit _unit = widget.current?.unit ?? AgeUnit.months;
  String? _problem;

  @override
  void initState() {
    super.initState();
    // Typing replaces the number instead of adding to it.
    _count.selection = TextSelection(baseOffset: 0, extentOffset: _count.text.length);
  }

  @override
  void dispose() {
    _count.dispose();
    super.dispose();
  }

  void _submit() {
    final count = ModAge.countIn(_count.text);
    if (count == null) {
      setState(() => _problem = 'Type a number from 1 to ${ModAge.maxCount}');
      return;
    }
    Navigator.of(context).pop<AgeChoice>((age: ModAge(count, _unit)));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Only show newer mods'),
    content: SizedBox(
      width: 360,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          HudField(
            label: 'Uploaded in the last',
            controller: _count,
            autofocus: true,
            maxLength: '${ModAge.maxCount}'.length,
            errorText: _problem,
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final unit in AgeUnit.values)
                HudChip(
                  label: '${unit.name[0].toUpperCase()}${unit.name.substring(1)}',
                  selected: unit == _unit,
                  onPressed: () => setState(() => _unit = unit),
                ),
            ],
          ),
        ],
      ),
    ),
    actions: [
      if (widget.current != null)
        TextButton(
          onPressed: () => Navigator.of(context).pop<AgeChoice>((age: null)),
          child: const Text('Any age'),
        ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Show')),
    ],
  );
}
