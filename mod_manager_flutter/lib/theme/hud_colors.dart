import 'package:flutter/material.dart';

/// The colours of the whole UI, one set per brightness.
@immutable
class HudColors extends ThemeExtension<HudColors> {
  const HudColors({
    required this.background,
    required this.rail,
    required this.surface,
    required this.raised,
    required this.control,
    required this.line,
    required this.faint,
    required this.text,
    required this.strong,
    required this.soft,
    required this.muted,
    required this.accent,
    required this.accentEdge,
    required this.onAccent,
    required this.warning,
    required this.onWarning,
    required this.danger,
    required this.dangerStrong,
    required this.dangerEdge,
    required this.dangerSurface,
  });

  final Color background;

  /// Sidebar and title bar.
  final Color rail;

  /// Tiles, rows, dialogs and menus.
  final Color surface;

  /// The selected entry of a list, tooltips and strips over the background.
  final Color raised;

  /// Buttons, chips and text fields.
  final Color control;

  /// Outlines and dividers.
  final Color line;

  /// Empty segments, the outline of something switched off, hovered controls.
  final Color faint;

  final Color text;

  /// Headings and the selected entry.
  final Color strong;

  /// Entries of a list that are not selected.
  final Color soft;

  /// Second rank text. Readable on every surface but [faint] and [line].
  final Color muted;

  final Color accent;
  final Color accentEdge;
  final Color onAccent;

  final Color warning;
  final Color onWarning;

  /// Text of destructive buttons and of warning banners.
  final Color danger;
  final Color dangerStrong;
  final Color dangerEdge;
  final Color dangerSurface;

  static const dark = HudColors(
    background: Color(0xFF0F0F0D),
    rail: Color(0xFF0B0B09),
    surface: Color(0xFF171612),
    raised: Color(0xFF1D1C17),
    control: Color(0xFF1A1915),
    line: Color(0xFF3B3930),
    faint: Color(0xFF2A2922),
    text: Color(0xFFE9E3D1),
    strong: Color(0xFFF3EDD9),
    soft: Color(0xFFBDB7A6),
    muted: Color(0xFF8A8574),
    accent: Color(0xFFE8A33D),
    accentEdge: Color(0xFF8C5F1D),
    onAccent: Color(0xFF14120C),
    warning: Color(0xFFD9603B),
    onWarning: Color(0xFF160A06),
    danger: Color(0xFFF0B9A6),
    dangerStrong: Color(0xFFFFD3C2),
    dangerEdge: Color(0xFF6B3022),
    dangerSurface: Color(0xFF24130D),
  );

  static const light = HudColors(
    background: Color(0xFFF2ECDC),
    rail: Color(0xFFE9E1CC),
    surface: Color(0xFFFAF6EA),
    raised: Color(0xFFFFFDF5),
    control: Color(0xFFFAF6EA),
    line: Color(0xFFB5AB91),
    faint: Color(0xFFDCD3BD),
    text: Color(0xFF28251C),
    strong: Color(0xFF12100A),
    soft: Color(0xFF474235),
    muted: Color(0xFF665F4C),
    accent: Color(0xFF8A5200),
    accentEdge: Color(0xFF5A3500),
    onAccent: Color(0xFFFFFAF0),
    warning: Color(0xFFB03A17),
    onWarning: Color(0xFFFFF6F0),
    danger: Color(0xFF8C2C0F),
    dangerStrong: Color(0xFF6B1D05),
    dangerEdge: Color(0xFFCB8F78),
    dangerSurface: Color(0xFFFAE3D8),
  );

  /// The set of the surrounding theme, or the one for its brightness when the
  /// theme carries none.
  static HudColors of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<HudColors>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  HudColors copyWith() => this;

  @override
  HudColors lerp(HudColors? other, double t) =>
      other == null || t < 0.5 ? this : other;
}
