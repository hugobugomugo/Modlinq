import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:modlinq/theme/hud_colors.dart';
import 'package:modlinq/theme/hud_theme.dart';

/// Contrast ratio of two opaque colours after WCAG 2.
double _contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  final lighter = first > second ? first : second;
  final darker = first > second ? second : first;
  return (lighter + 0.05) / (darker + 0.05);
}

void main() {
  const minimum = 4.5;

  for (final brightness in Brightness.values) {
    final colors = brightness == Brightness.dark
        ? HudColors.dark
        : HudColors.light;

    test('${brightness.name}: every text colour reads on every surface', () {
      final surfaces = {
        'background': colors.background,
        'rail': colors.rail,
        'surface': colors.surface,
        'raised': colors.raised,
        'control': colors.control,
      };
      final inks = {
        'text': colors.text,
        'strong': colors.strong,
        'soft': colors.soft,
        'muted': colors.muted,
        'accent': colors.accent,
        'warning': colors.warning,
        'danger': colors.danger,
      };
      for (final surface in surfaces.entries) {
        for (final ink in inks.entries) {
          expect(
            _contrast(ink.value, surface.value),
            greaterThanOrEqualTo(minimum),
            reason: '${ink.key} on ${surface.key}',
          );
        }
      }
    });

    test('${brightness.name}: text on filled boxes reads', () {
      final pairs = {
        'accent': (colors.onAccent, colors.accent),
        'warning': (colors.onWarning, colors.warning),
        'banner': (colors.danger, colors.dangerSurface),
        'banner name': (colors.dangerStrong, colors.dangerSurface),
        'picked segment': (colors.strong, colors.line),
        'hovered control': (colors.text, colors.faint),
      };
      for (final pair in pairs.entries) {
        expect(
          _contrast(pair.value.$1, pair.value.$2),
          greaterThanOrEqualTo(minimum),
          reason: pair.key,
        );
      }
    });

    test('${brightness.name}: button text reads in every state', () {
      final theme = hudTheme(brightness);
      final styles = {
        'filled': theme.filledButtonTheme.style!,
        'elevated': theme.elevatedButtonTheme.style!,
        'outlined': theme.outlinedButtonTheme.style!,
        'text': theme.textButtonTheme.style!,
      };
      for (final style in styles.entries) {
        for (final states in const [
          <WidgetState>{},
          {WidgetState.hovered},
          {WidgetState.focused},
          {WidgetState.disabled},
        ]) {
          final fill = style.value.backgroundColor!.resolve(states)!;
          final ink = style.value.foregroundColor!.resolve(states)!;
          expect(
            _contrast(ink, fill.a == 0 ? colors.surface : fill),
            greaterThanOrEqualTo(minimum),
            reason: '${style.key} $states',
          );
        }
      }
    });
  }
}
