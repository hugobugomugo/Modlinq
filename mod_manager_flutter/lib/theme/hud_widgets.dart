import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'hud_colors.dart';
import 'hud_text.dart';
import 'hud_theme.dart';
import 'pixel_border.dart';

/// Name above a group of rows.
class HudLabel extends StatelessWidget {
  final String text;

  const HudLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: HudText.label.copyWith(color: HudColors.of(context).muted),
  );
}

/// Flat box with the stepped outline.
class HudBox extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  final Color? fill;
  final Color? edge;

  const HudBox({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
    this.fill,
    this.edge,
  });

  @override
  Widget build(BuildContext context) {
    final colors = HudColors.of(context);
    return Container(
      padding: padding,
      decoration: ShapeDecoration(
        color: fill ?? colors.surface,
        shape: PixelBorder.of(edge ?? colors.line),
      ),
      child: child,
    );
  }
}

/// A row of square segments: mods that are on, health of a pack, progress of
/// a download.
class SegmentBar extends StatelessWidget {
  final int filled;
  final int segments;
  final Size segment;

  const SegmentBar({
    super.key,
    required this.filled,
    required this.segments,
    this.segment = const Size(8, 12),
  });

  static const double _gap = 2;
  static const int _most = 40;

  /// Segments to fill when [count] of [total] things are on. The first one
  /// lights up as soon as anything is on, the last one only when all are.
  static int filledFor(int count, int total, int segments) {
    if (count < 0 || count > total) {
      throw ArgumentError.value(count, 'count', 'must be within 0..$total');
    }
    if (segments < 0 || segments > _most) {
      throw ArgumentError.value(
        segments,
        'segments',
        'must be within 0..$_most',
      );
    }
    if (count == 0 || segments == 0) return 0;
    final share = count * segments ~/ total;
    return share == 0 ? 1 : share;
  }

  @override
  Widget build(BuildContext context) {
    if (segments < 0 || segments > _most || filled < 0 || filled > segments) {
      throw StateError('$filled of $segments segments');
    }
    final colors = HudColors.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < segments; i++)
          Padding(
            padding: EdgeInsets.only(left: i == 0 ? 0 : _gap),
            child: SizedBox.fromSize(
              size: segment,
              child: ColoredBox(
                color: i < filled ? colors.accent : colors.faint,
              ),
            ),
          ),
      ],
    );
  }
}

/// One of several filters, with how many things it shows.
class HudChip extends StatelessWidget {
  /// A small square picture before the label.
  final Widget? icon;
  final String label;
  final int? count;
  final bool selected;
  final VoidCallback? onPressed;

  const HudChip({
    super.key,
    this.icon,
    required this.label,
    this.count,
    this.selected = false,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = HudColors.of(context);
    return MergeSemantics(
      child: Semantics(
        selected: selected,
        child: OutlinedButton(
          style: hudButtonStyle(
            colors,
            fill: selected ? colors.accent : colors.control,
            hoverFill: selected ? colors.accent : colors.faint,
            ink: selected ? colors.onAccent : colors.muted,
            hoverInk: selected ? colors.onAccent : colors.text,
            edge: selected ? colors.accentEdge : colors.line,
            focusEdge: selected ? colors.strong : colors.accent,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            minimumSize: const Size(0, 30),
            textStyle: HudText.note,
          ),
          onPressed: onPressed,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                SizedBox.square(dimension: 20, child: icon),
                const SizedBox(width: 6),
              ],
              Text(label),
              if (count != null) ...[
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: HudText.mono.copyWith(fontWeight: FontWeight.w500),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A button that stays lit while something is on.
class HudToggleButton extends StatelessWidget {
  final String label;
  final bool on;
  final VoidCallback? onPressed;

  const HudToggleButton({
    super.key,
    required this.label,
    required this.on,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = HudColors.of(context);
    return MergeSemantics(
      child: Semantics(
        toggled: on,
        child: OutlinedButton(
          style: hudButtonStyle(
            colors,
            fill: on ? colors.raised : colors.control,
            hoverFill: colors.faint,
            ink: on ? colors.strong : colors.text,
            edge: on ? colors.accent : colors.line,
            focusEdge: on ? colors.strong : colors.accent,
          ),
          onPressed: onPressed,
          child: Text(label),
        ),
      ),
    );
  }
}

/// One line of a navigation column: a game, or a page.
class HudNavEntry extends StatelessWidget {
  final String label;

  /// Game code or icon in front of the label.
  final Widget? code;

  /// Small state at the end of the line, such as the percent of a download.
  final Widget? state;

  /// More than the label says, shown on hover.
  final String? tooltip;
  final bool selected;

  /// Greyed, for something that is not ready.
  final bool dimmed;

  /// Leaves only [code] and moves the label into the tooltip.
  final bool compact;
  final VoidCallback onPressed;

  const HudNavEntry({
    super.key,
    required this.label,
    this.code,
    this.state,
    this.tooltip,
    this.selected = false,
    this.dimmed = false,
    this.compact = false,
    required this.onPressed,
  });

  static const double _codeWidth = 26;

  @override
  Widget build(BuildContext context) {
    if (label.isEmpty) throw StateError('a navigation entry needs a label');
    if (compact && code == null) throw StateError('$label has no short form');
    final colors = HudColors.of(context);
    final ink = dimmed ? colors.muted : colors.soft;
    final entry = MergeSemantics(
      child: Semantics(
        selected: selected,
        label: compact ? label : null,
        child: OutlinedButton(
          style: hudButtonStyle(
            colors,
            fill: selected ? colors.raised : Colors.transparent,
            hoverFill: colors.raised,
            ink: selected ? colors.strong : ink,
            hoverInk: colors.strong,
            edge: selected ? colors.accent : Colors.transparent,
            focusEdge: selected ? colors.strong : colors.accent,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            textStyle: HudText.body,
          ),
          onPressed: onPressed,
          child: compact ? code : _line(colors),
        ),
      ),
    );
    final hint = tooltip ?? (compact ? label : null);
    return hint == null ? entry : Tooltip(message: hint, child: entry);
  }

  Widget _line(HudColors colors) => Row(
    children: [
      if (code != null) ...[
        SizedBox(
          width: _codeWidth,
          child: Align(alignment: Alignment.centerLeft, child: code),
        ),
        const SizedBox(width: 8),
      ],
      Expanded(
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      if (state != null)
        Padding(
          padding: const EdgeInsets.only(left: 6),
          child: DefaultTextStyle(
            style: HudText.meta.copyWith(color: colors.muted),
            child: state!,
          ),
        ),
    ],
  );
}

/// Stands in for a page whose content is still being read.
class HudLoading extends StatelessWidget {
  final String label;

  const HudLoading(this.label, {super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        HudLabel(label),
        const SizedBox(height: 10),
        const SizedBox(width: 160, child: LinearProgressIndicator()),
      ],
    ),
  );
}

/// Says in the middle of a page why there is nothing on it and what to do
/// about it.
class HudNotice extends StatelessWidget {
  final String title;
  final String? text;
  final List<Widget> actions;

  const HudNotice({
    super.key,
    required this.title,
    this.text,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    final muted = HudColors.of(context).muted;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, textAlign: TextAlign.center, style: HudText.title),
              if (text != null) ...[
                const SizedBox(height: 4),
                SelectableText(
                  text!,
                  textAlign: TextAlign.center,
                  style: HudText.small.copyWith(color: muted),
                ),
              ],
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: actions,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

enum HudTone { plain, accent, warning }

/// A tile that can be pressed, with the accent as its outline while [on].
class HudTile extends StatelessWidget {
  final bool on;

  /// Outline instead of the one that says on or off.
  final Color? edge;
  final VoidCallback onPressed;
  final Widget child;

  const HudTile({
    super.key,
    this.on = false,
    this.edge,
    required this.onPressed,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final colors = HudColors.of(context);
    return OutlinedButton(
      style: hudButtonStyle(
        colors,
        fill: colors.surface,
        hoverFill: colors.raised,
        ink: on ? colors.strong : colors.text,
        edge: edge ?? (on ? colors.accent : colors.line),
        hoverEdge: edge ?? (on ? colors.accent : colors.muted),
        focusEdge: edge ?? (on ? colors.accent : colors.line),
        padding: const EdgeInsets.all(PixelBorder.width),
      ).copyWith(foregroundBuilder: _withFocusRing),
      onPressed: onPressed,
      child: child,
    );
  }

  /// The outline already says on or off, so the focus gets one of its own
  /// around the tile.
  static Widget _withFocusRing(
    BuildContext context,
    Set<WidgetState> states,
    Widget? child,
  ) {
    const outside = -PixelBorder.width * 3;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(child: child ?? const SizedBox.shrink()),
        if (states.contains(WidgetState.focused))
          Positioned.fill(
            left: outside,
            top: outside,
            right: outside,
            bottom: outside,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  shape: PixelBorder.of(HudColors.of(context).accent),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Picks one of a list too long for buttons.
class HudDropdown<T> extends StatelessWidget {
  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;

  const HudDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) throw ArgumentError.value(items, 'items');
    final colors = HudColors.of(context);
    return DropdownButtonFormField<T>(
      initialValue: value,
      isExpanded: true,
      elevation: 0,
      borderRadius: BorderRadius.zero,
      dropdownColor: colors.raised,
      icon: const Icon(Icons.expand_more_sharp, size: 16),
      style: HudText.body.copyWith(color: colors.text),
      items: items,
      onChanged: onChanged,
    );
  }
}

/// Short state in a filled plate, readable on top of a picture.
class HudBadge extends StatelessWidget {
  final String text;
  final HudTone tone;
  final IconData? icon;

  const HudBadge(this.text, {super.key, this.tone = HudTone.accent, this.icon});

  @override
  Widget build(BuildContext context) {
    final colors = HudColors.of(context);
    final (fill, ink) = switch (tone) {
      HudTone.plain => (colors.rail, colors.text),
      HudTone.accent => (colors.accent, colors.onAccent),
      HudTone.warning => (colors.warning, colors.onWarning),
    };
    return Container(
      height: 18,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      color: fill,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) Icon(icon, size: 12, color: ink),
          if (icon != null && text.isNotEmpty) const SizedBox(width: 4),
          if (text.isNotEmpty)
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: HudText.meta.copyWith(color: ink),
              ),
            ),
        ],
      ),
    );
  }
}

/// A line of trouble above the content it is about.
class HudBanner extends StatelessWidget {
  /// What the trouble is about, set off from [text].
  final String? lead;
  final String text;
  final Widget? action;

  const HudBanner({super.key, this.lead, required this.text, this.action});

  @override
  Widget build(BuildContext context) {
    final colors = HudColors.of(context);
    return HudBox(
      fill: colors.dangerSurface,
      edge: colors.dangerEdge,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  if (lead != null)
                    TextSpan(
                      text: '$lead ',
                      style: TextStyle(
                        color: colors.dangerStrong,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  TextSpan(text: text),
                ],
              ),
              style: HudText.small.copyWith(color: colors.danger),
            ),
          ),
          if (action != null) ...[const SizedBox(width: 12), action!],
        ],
      ),
    );
  }
}

/// Marks a tile for an action on several at once.
class HudTickBox extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;

  /// What a screen reader says, such as the name of the mod.
  final String label;

  /// Outline of the empty box, to match the tile it sits on.
  final Color? edge;

  const HudTickBox({
    super.key,
    required this.value,
    required this.onChanged,
    required this.label,
    this.edge,
  });

  @override
  Widget build(BuildContext context) {
    final colors = HudColors.of(context);
    final change = onChanged;
    return MergeSemantics(
      child: Semantics(
        label: label,
        checked: value,
        child: OutlinedButton(
          style: hudButtonStyle(
            colors,
            fill: value ? colors.text : colors.control,
            hoverFill: value ? colors.text : colors.faint,
            ink: colors.background,
            edge: value ? colors.text : edge ?? colors.line,
            padding: EdgeInsets.zero,
            minimumSize: const Size(20, 20),
          ),
          onPressed: change == null ? null : () => change(!value),
          child: SizedBox.square(
            dimension: 16,
            child: value ? const Icon(Icons.check_sharp, size: 12) : null,
          ),
        ),
      ),
    );
  }
}

/// A tick box with its text beside it; a click on either changes it.
class HudTickRow extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  final String label;

  const HudTickRow({
    super.key,
    required this.value,
    required this.onChanged,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    if (label.isEmpty) {
      throw ArgumentError.value(label, 'label', 'must not be empty');
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: () => onChanged(!value),
        child: Row(
          children: [
            HudTickBox(value: value, onChanged: onChanged, label: label),
            const SizedBox(width: 10),
            Expanded(child: ExcludeSemantics(child: Text(label))),
          ],
        ),
      ),
    );
  }
}

/// On or off. The state is also written out, so it does not hang on colour.
class HudSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool>? onChanged;

  const HudSwitch({super.key, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final colors = HudColors.of(context);
    final change = onChanged;
    final lit = value && change != null;
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExcludeSemantics(
              child: Text(
                value ? 'On' : 'Off',
                style: HudText.label.copyWith(
                  color: lit ? colors.accent : colors.muted,
                ),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              style: hudButtonStyle(
                colors,
                fill: lit ? colors.accent : colors.control,
                hoverFill: lit ? colors.accent : colors.faint,
                ink: colors.muted,
                edge: lit ? colors.accentEdge : colors.line,
                focusEdge: lit ? colors.strong : colors.accent,
                padding: const EdgeInsets.all(5),
                minimumSize: const Size(44, 24),
              ),
              onPressed: change == null ? null : () => change(!value),
              child: Container(
                width: 34,
                height: 14,
                alignment: value ? Alignment.centerRight : Alignment.centerLeft,
                child: SizedBox(
                  width: 14,
                  height: 14,
                  child: ColoredBox(
                    color: lit ? colors.onAccent : colors.muted,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A text field with its label above it.
class HudField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final String? hint;
  final String? errorText;
  final int? maxLength;
  final bool autofocus;
  final ValueChanged<String>? onSubmitted;

  const HudField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.errorText,
    this.maxLength,
    this.autofocus = false,
    this.onSubmitted,
  });

  @override
  Widget build(BuildContext context) {
    if (label.isEmpty) {
      throw ArgumentError.value(label, 'label', 'must not be empty');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: Text(
            label,
            style: HudText.small.copyWith(color: HudColors.of(context).muted),
          ),
        ),
        const SizedBox(height: 4),
        Semantics(
          label: label,
          child: TextField(
            controller: controller,
            autofocus: autofocus,
            maxLength: maxLength,
            decoration: InputDecoration(
              hintText: hint,
              errorText: errorText,
              counterText: '',
            ),
            onSubmitted: onSubmitted,
          ),
        ),
      ],
    );
  }
}

/// The search of a screen. Ctrl+F jumps into it from anywhere on that screen,
/// Esc empties it.
class HudSearchField extends StatefulWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// Gets Esc first. True when it had something to do: the search stays then.
  final bool Function()? onEscape;

  const HudSearchField({
    super.key,
    required this.controller,
    required this.hint,
    this.onChanged,
    this.onSubmitted,
    this.onEscape,
  });

  static const double width = 264;
  static const double height = 34;

  @override
  State<HudSearchField> createState() => _HudSearchFieldState();
}

class _HudSearchFieldState extends State<HudSearchField> {
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _focus.dispose();
    super.dispose();
  }

  /// A dialog or menu on top keeps both keys for itself.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || !mounted) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;

    if (event.logicalKey == LogicalKeyboardKey.keyF &&
        HardwareKeyboard.instance.isControlPressed) {
      _focus.requestFocus();
      widget.controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: widget.controller.text.length,
      );
      return true;
    }
    if (event.logicalKey != LogicalKeyboardKey.escape) return false;
    if (widget.onEscape?.call() ?? false) return true;
    if (widget.controller.text.isEmpty) return false;
    _clear();
    return true;
  }

  void _clear() {
    widget.controller.clear();
    widget.onChanged?.call('');
    widget.onSubmitted?.call('');
  }

  @override
  Widget build(BuildContext context) {
    final colors = HudColors.of(context);
    return SizedBox(
      width: HudSearchField.width,
      height: HudSearchField.height,
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: widget.controller,
        builder: (context, value, _) => TextField(
          controller: widget.controller,
          focusNode: _focus,
          onChanged: widget.onChanged,
          onSubmitted: widget.onSubmitted,
          style: HudText.small.copyWith(color: colors.text),
          decoration: InputDecoration(
            hintText: widget.hint,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 9,
            ),
            suffixIconConstraints: const BoxConstraints(minHeight: 30),
            suffixIcon: value.text.isEmpty
                ? Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Center(
                      widthFactor: 1,
                      child: Text(
                        'Ctrl F',
                        style: HudText.mono.copyWith(color: colors.muted),
                      ),
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.only(right: 3),
                    child: IconButton(
                      onPressed: _clear,
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close_sharp, size: 14),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Opens a menu at [at], or right under the widget of [context].
Future<T?> showHudMenu<T>(
  BuildContext context, {
  required List<PopupMenuEntry<T>> items,
  Offset? at,
}) async {
  final window = Navigator.of(context).overlay?.context.findRenderObject();
  final owner = context.findRenderObject();
  if (window is! RenderBox || owner is! RenderBox) return null;

  final under = Offset(0, owner.size.height + 4);
  final anchor = at == null
      ? owner.localToGlobal(under, ancestor: window) & Size(owner.size.width, 0)
      : window.globalToLocal(at) & Size.zero;
  return showMenu<T>(
    context: context,
    popUpAnimationStyle: AnimationStyle.noAnimation,
    position: RelativeRect.fromRect(anchor, Offset.zero & window.size),
    items: items,
  );
}

/// One line of a menu, as high as a button. [checked] leaves room for a tick
/// in front, [note] adds a smaller second line.
PopupMenuItem<T> hudMenuItem<T>(
  T value,
  String text, {
  bool enabled = true,
  bool danger = false,
  bool? checked,
  String? note,
}) => PopupMenuItem<T>(
  value: value,
  enabled: enabled,
  height: hudControlHeight,
  child: _MenuLine(text, danger: danger, checked: checked, note: note),
);

class _MenuLine extends StatelessWidget {
  final String text;
  final bool danger;
  final bool? checked;
  final String? note;

  const _MenuLine(this.text, {required this.danger, this.checked, this.note});

  @override
  Widget build(BuildContext context) {
    final colors = HudColors.of(context);
    final label = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: danger ? TextStyle(color: colors.danger) : null,
    );
    final body = note == null
        ? label
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                label,
                Text(note!, style: HudText.note.copyWith(color: colors.muted)),
              ],
            ),
          );
    if (checked == null) return body;
    return Semantics(
      checked: checked,
      child: Row(
        children: [
          SizedBox(
            width: 20,
            child: checked!
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: Icon(
                      Icons.check_sharp,
                      size: 14,
                      color: colors.accent,
                    ),
                  )
                : null,
          ),
          Flexible(child: body),
        ],
      ),
    );
  }
}

/// A short message at the bottom of the window, no wider than its text.
SnackBar hudSnackBar(
  BuildContext context,
  String text, {
  bool failed = false,
  Duration duration = const Duration(seconds: 4),
}) {
  final colors = HudColors.of(context);
  return SnackBar(
    duration: duration,
    padding: EdgeInsets.zero,
    backgroundColor: Colors.transparent,
    shape: const PixelBorder(),
    content: Center(
      heightFactor: 1,
      child: HudBox(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        fill: failed ? colors.dangerSurface : colors.raised,
        edge: failed ? colors.dangerEdge : colors.accentEdge,
        child: Text(
          text,
          style: HudText.small.copyWith(
            color: failed ? colors.danger : colors.text,
          ),
        ),
      ),
    ),
  );
}
