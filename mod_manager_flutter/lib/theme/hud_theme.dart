import 'package:flutter/material.dart';

import 'hud_colors.dart';
import 'hud_text.dart';
import 'pixel_border.dart';

/// Height of buttons and one line fields, outline included.
const double hudControlHeight = 32;

/// The app theme for [brightness]. Standard Material widgets take the whole
/// look from here.
ThemeData hudTheme(Brightness brightness) {
  final colors = brightness == Brightness.dark
      ? HudColors.dark
      : HudColors.light;
  final base = ThemeData(
    brightness: brightness,
    colorScheme: _colorScheme(brightness, colors),
    extensions: [colors],
    fontFamily: HudText.sansFamily,
    textTheme: _textTheme(colors),
    iconTheme: IconThemeData(color: colors.soft, size: 16),
    scaffoldBackgroundColor: colors.background,
    canvasColor: colors.surface,
    dividerColor: colors.line,
    hintColor: colors.muted,
    disabledColor: colors.muted,
    hoverColor: colors.faint,
    focusColor: colors.faint,
    highlightColor: Colors.transparent,
    splashColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );
  return _withFields(_withButtons(_withOverlays(base, colors), colors), colors);
}

/// The colours one button takes. Primary, normal and danger differ in nothing
/// else.
ButtonStyle hudButtonStyle(
  HudColors colors, {
  required Color fill,
  required Color hoverFill,
  required Color ink,
  Color? hoverInk,
  required Color edge,
  Color? hoverEdge,
  Color? focusEdge,
  EdgeInsets padding = const EdgeInsets.symmetric(horizontal: 12),
  Size minimumSize = const Size(0, hudControlHeight),
  TextStyle textStyle = HudText.button,
}) {
  BorderSide side(Color color) =>
      BorderSide(color: color, width: PixelBorder.width);
  final inks = WidgetStateProperty.resolveWith((states) {
    if (states.contains(WidgetState.disabled)) return colors.muted;
    return states.contains(WidgetState.hovered) ? hoverInk ?? ink : ink;
  });
  return ButtonStyle(
    textStyle: WidgetStatePropertyAll(textStyle),
    foregroundColor: inks,
    iconColor: inks,
    iconSize: const WidgetStatePropertyAll(14),
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return Colors.transparent;
      return states.contains(WidgetState.hovered) ? hoverFill : fill;
    }),
    side: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) return side(colors.faint);
      if (states.contains(WidgetState.focused)) {
        return side(focusEdge ?? colors.accent);
      }
      return side(
        states.contains(WidgetState.hovered) ? hoverEdge ?? edge : edge,
      );
    }),
    shape: const WidgetStatePropertyAll(PixelBorder()),
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    shadowColor: const WidgetStatePropertyAll(Colors.transparent),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    elevation: const WidgetStatePropertyAll(0),
    padding: WidgetStatePropertyAll(padding),
    minimumSize: WidgetStatePropertyAll(minimumSize),
    maximumSize: const WidgetStatePropertyAll(Size.infinite),
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    animationDuration: Duration.zero,
    splashFactory: NoSplash.splashFactory,
    foregroundBuilder: _pushedContent,
  );
}

/// The one button that takes something away for good.
ButtonStyle hudDangerButton(BuildContext context) {
  final colors = HudColors.of(context);
  return hudButtonStyle(
    colors,
    fill: colors.control,
    hoverFill: colors.dangerSurface,
    ink: colors.danger,
    edge: colors.dangerEdge,
  );
}

/// A pressed button moves its content down at once and back at once.
Widget _pushedContent(
  BuildContext context,
  Set<WidgetState> states,
  Widget? child,
) => Transform.translate(
  offset: Offset(0, states.contains(WidgetState.pressed) ? 2 : 0),
  child: child,
);

ColorScheme _colorScheme(Brightness brightness, HudColors colors) =>
    ColorScheme(
      brightness: brightness,
      primary: colors.accent,
      onPrimary: colors.onAccent,
      primaryContainer: colors.accent,
      onPrimaryContainer: colors.onAccent,
      secondary: colors.accent,
      onSecondary: colors.onAccent,
      secondaryContainer: colors.raised,
      onSecondaryContainer: colors.strong,
      tertiary: colors.accent,
      onTertiary: colors.onAccent,
      error: colors.warning,
      onError: colors.onWarning,
      errorContainer: colors.dangerSurface,
      onErrorContainer: colors.danger,
      surface: colors.background,
      onSurface: colors.text,
      onSurfaceVariant: colors.muted,
      surfaceDim: colors.background,
      surfaceBright: colors.raised,
      surfaceContainerLowest: colors.rail,
      surfaceContainerLow: colors.surface,
      surfaceContainer: colors.surface,
      surfaceContainerHigh: colors.surface,
      surfaceContainerHighest: colors.raised,
      outline: colors.line,
      outlineVariant: colors.faint,
      shadow: Colors.transparent,
      scrim: Colors.black,
      inverseSurface: colors.raised,
      onInverseSurface: colors.text,
      inversePrimary: colors.accent,
      surfaceTint: Colors.transparent,
    );

TextTheme _textTheme(HudColors colors) {
  final heading = HudText.heading.copyWith(color: colors.strong);
  final title = HudText.title.copyWith(color: colors.text);
  final body = HudText.body.copyWith(color: colors.text);
  final button = HudText.button.copyWith(color: colors.text);
  return TextTheme(
    displayLarge: heading,
    displayMedium: heading,
    displaySmall: heading,
    headlineLarge: heading,
    headlineMedium: heading,
    headlineSmall: heading,
    titleLarge: title,
    titleMedium: title,
    titleSmall: title,
    bodyLarge: body,
    bodyMedium: body,
    bodySmall: HudText.small.copyWith(color: colors.muted),
    labelLarge: button,
    labelMedium: button,
    labelSmall: HudText.note.copyWith(color: colors.text),
  );
}

/// Everything that floats above a page.
ThemeData _withOverlays(ThemeData base, HudColors colors) {
  final box = PixelBorder.of(colors.line);
  return base.copyWith(
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surface,
      elevation: 0,
      shape: box,
      titleTextStyle: HudText.heading.copyWith(color: colors.strong),
      contentTextStyle: HudText.body.copyWith(color: colors.text),
      barrierColor: Colors.black.withValues(alpha: 0.6),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: colors.surface,
      elevation: 0,
      shape: box,
      menuPadding: const EdgeInsets.symmetric(vertical: 4),
      textStyle: HudText.small.copyWith(color: colors.text),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => HudText.small.copyWith(
          color: states.contains(WidgetState.disabled)
              ? colors.muted
              : colors.text,
        ),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: ShapeDecoration(color: colors.raised, shape: box),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      textStyle: HudText.small.copyWith(color: colors.text),
      waitDuration: const Duration(milliseconds: 400),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      width: 560,
      backgroundColor: colors.raised,
      elevation: 0,
      shape: PixelBorder.of(colors.accentEdge),
      contentTextStyle: HudText.small.copyWith(color: colors.text),
      actionTextColor: colors.accent,
    ),
  );
}

ThemeData _withButtons(ThemeData base, HudColors colors) {
  final normal = hudButtonStyle(
    colors,
    fill: colors.control,
    hoverFill: colors.faint,
    ink: colors.text,
    edge: colors.line,
  );
  final primary = hudButtonStyle(
    colors,
    fill: colors.accent,
    hoverFill: Color.lerp(colors.accent, colors.onAccent, 0.12)!,
    ink: colors.onAccent,
    edge: colors.accentEdge,
    focusEdge: colors.strong,
  );
  return base.copyWith(
    filledButtonTheme: FilledButtonThemeData(style: primary),
    elevatedButtonTheme: ElevatedButtonThemeData(style: primary),
    outlinedButtonTheme: OutlinedButtonThemeData(style: normal),
    textButtonTheme: TextButtonThemeData(style: normal),
    iconButtonTheme: IconButtonThemeData(style: _iconButton(colors)),
    checkboxTheme: _checkbox(colors),
    listTileTheme: ListTileThemeData(
      iconColor: colors.soft,
      textColor: colors.text,
      titleTextStyle: HudText.body,
      subtitleTextStyle: HudText.small.copyWith(color: colors.muted),
      minTileHeight: hudControlHeight,
      minVerticalPadding: 6,
      horizontalTitleGap: 10,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: colors.control,
      side: BorderSide(color: colors.line, width: PixelBorder.width),
      shape: const PixelBorder(),
      labelStyle: HudText.note.copyWith(color: colors.text),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
      elevation: 0,
      pressElevation: 0,
      iconTheme: IconThemeData(color: colors.soft, size: 14),
      deleteIconColor: colors.soft,
    ),
    tabBarTheme: TabBarThemeData(
      indicator: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.accent, width: 2)),
      ),
      indicatorSize: TabBarIndicatorSize.tab,
      dividerColor: colors.line,
      dividerHeight: 2,
      labelColor: colors.strong,
      labelStyle: HudText.label,
      unselectedLabelColor: colors.muted,
      unselectedLabelStyle: HudText.label,
    ),
  );
}

/// Text fields, scrolling and progress.
ThemeData _withFields(ThemeData base, HudColors colors) {
  return base.copyWith(
    inputDecorationTheme: _inputs(colors),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: colors.accent,
      linearTrackColor: colors.faint,
      linearMinHeight: 6,
      borderRadius: BorderRadius.zero,
      strokeWidth: 2,
      strokeCap: StrokeCap.butt,
    ),
    scrollbarTheme: ScrollbarThemeData(
      radius: Radius.zero,
      thickness: const WidgetStatePropertyAll(6),
      thumbColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.hovered) ||
                states.contains(WidgetState.dragged)
            ? colors.muted
            : colors.line,
      ),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: colors.accent,
      selectionColor: colors.accent.withValues(alpha: 0.35),
      selectionHandleColor: colors.accent,
    ),
    dividerTheme: DividerThemeData(color: colors.line, thickness: 2, space: 2),
  );
}

ButtonStyle _iconButton(HudColors colors) => hudButtonStyle(
  colors,
  fill: Colors.transparent,
  hoverFill: colors.faint,
  ink: colors.soft,
  hoverInk: colors.strong,
  edge: Colors.transparent,
  padding: const EdgeInsets.all(6),
  minimumSize: const Size(28, 28),
).copyWith(iconSize: const WidgetStatePropertyAll(16));

InputDecorationThemeData _inputs(HudColors colors) {
  final idle = PixelInputBorder.of(colors.line);
  final failed = PixelInputBorder.of(colors.warning);
  return InputDecorationThemeData(
    filled: true,
    fillColor: colors.control,
    hoverColor: Colors.transparent,
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    hintStyle: HudText.small.copyWith(color: colors.muted),
    labelStyle: HudText.small.copyWith(color: colors.muted),
    errorStyle: HudText.small.copyWith(color: colors.warning),
    prefixIconColor: colors.muted,
    suffixIconColor: colors.muted,
    border: idle,
    enabledBorder: idle,
    disabledBorder: PixelInputBorder.of(colors.faint),
    focusedBorder: PixelInputBorder.of(colors.accent),
    errorBorder: failed,
    focusedErrorBorder: failed,
  );
}

CheckboxThemeData _checkbox(HudColors colors) => CheckboxThemeData(
  shape: const PixelBorder(),
  side: WidgetStateBorderSide.resolveWith((states) {
    final marked =
        states.contains(WidgetState.focused) ||
        states.contains(WidgetState.selected);
    return BorderSide(
      color: marked ? colors.accent : colors.line,
      width: PixelBorder.width,
    );
  }),
  fillColor: WidgetStateProperty.resolveWith(
    (states) =>
        states.contains(WidgetState.selected) ? colors.accent : colors.control,
  ),
  checkColor: WidgetStatePropertyAll(colors.onAccent),
  overlayColor: const WidgetStatePropertyAll(Colors.transparent),
  splashRadius: 0,
);
