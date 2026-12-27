import 'package:flutter/material.dart';

/// The outline of [rect] with a square of [step] left out at each corner.
Path _steppedPath(Rect rect, double step) {
  if (!step.isFinite || step < 0) throw ArgumentError.value(step, 'step');
  if (!rect.isFinite || rect.shortestSide < step * 2) {
    return Path()..addRect(rect);
  }

  final Rect(:left, :top, :right, :bottom) = rect;
  return Path()..addPolygon([
    Offset(left + step, top),
    Offset(right - step, top),
    Offset(right - step, top + step),
    Offset(right, top + step),
    Offset(right, bottom - step),
    Offset(right - step, bottom - step),
    Offset(right - step, bottom),
    Offset(left + step, bottom),
    Offset(left + step, bottom - step),
    Offset(left, bottom - step),
    Offset(left, top + step),
    Offset(left + step, top + step),
  ], true);
}

/// Four bars that stop short of the corners. Drawn without smoothing, so a bar
/// on a half pixel is moved instead of blurred.
void _paintBars(Canvas canvas, Rect rect, BorderSide side) {
  final width = side.width;
  if (side.style == BorderStyle.none || width <= 0) return;
  if (!rect.isFinite || rect.shortestSide < width * 2) return;

  final Rect(:left, :top, :right, :bottom) = rect;
  final paint = Paint()
    ..color = side.color
    ..isAntiAlias = false;
  canvas
    ..drawRect(
      Rect.fromLTRB(left + width, top, right - width, top + width),
      paint,
    )
    ..drawRect(
      Rect.fromLTRB(left + width, bottom - width, right - width, bottom),
      paint,
    )
    ..drawRect(
      Rect.fromLTRB(left, top + width, left + width, bottom - width),
      paint,
    )
    ..drawRect(
      Rect.fromLTRB(right - width, top + width, right, bottom - width),
      paint,
    );
}

/// The one shape of the UI: a square box whose outline has its corners left
/// out, the way a sprite is drawn.
class PixelBorder extends OutlinedBorder {
  const PixelBorder({super.side});

  /// Width of every outline.
  static const double width = 2;

  /// A box with an outline in [color].
  PixelBorder.of(Color color)
    : super(
        side: BorderSide(color: color, width: width),
      );

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.width);

  @override
  PixelBorder copyWith({BorderSide? side}) =>
      PixelBorder(side: side ?? this.side);

  @override
  PixelBorder scale(double t) => PixelBorder(side: side.scale(t));

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRect(rect.deflate(side.width));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      _steppedPath(rect, side.width);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) =>
      _paintBars(canvas, rect, side);

  @override
  bool operator ==(Object other) => other is PixelBorder && other.side == side;

  @override
  int get hashCode => side.hashCode;
}

/// [PixelBorder] for text fields, which insist on their own base class.
class PixelInputBorder extends InputBorder {
  const PixelInputBorder({super.borderSide});

  /// A field with an outline in [color].
  PixelInputBorder.of(Color color)
    : super(
        borderSide: BorderSide(color: color, width: PixelBorder.width),
      );

  @override
  bool get isOutline => true;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(borderSide.width);

  @override
  PixelInputBorder copyWith({BorderSide? borderSide}) =>
      PixelInputBorder(borderSide: borderSide ?? this.borderSide);

  @override
  PixelInputBorder scale(double t) =>
      PixelInputBorder(borderSide: borderSide.scale(t));

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      Path()..addRect(rect.deflate(borderSide.width));

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      _steppedPath(rect, borderSide.width);

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    double? gapStart,
    double gapExtent = 0,
    double gapPercentage = 0,
    TextDirection? textDirection,
  }) => _paintBars(canvas, rect, borderSide);

  @override
  bool operator ==(Object other) =>
      other is PixelInputBorder && other.borderSide == borderSide;

  @override
  int get hashCode => borderSide.hashCode;
}
