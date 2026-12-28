import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// A mod's cover art, decoded at the size the card actually draws it.
///
/// Covers used to go through a plain `Image.file` with no cache size and the
/// default [FilterQuality.low]. That decodes a 1600px GameBanana preview at
/// full size and then throws away pixels with a single bilinear tap, which is
/// what made covers look pixelated and noisy; small previews that get blown up
/// to card size looked blocky for the same reason.
///
/// Decoding to the card's own pixel size and sampling with [FilterQuality
/// .medium] (bilinear plus mipmaps) fixes both ends and cuts the memory a grid
/// of covers holds, since each bitmap is kept at display size instead of
/// source size.
class ModCoverImage extends StatelessWidget {
  const ModCoverImage({
    super.key,
    required this.image,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.errorBuilder,
  });

  /// Cover on disk, the common case: an installed mod's preview image.
  ModCoverImage.file(
    File file, {
    super.key,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.errorBuilder,
  }) : image = FileImage(file);

  /// Cover served by GameBanana, used while browsing the marketplace.
  ModCoverImage.network(
    String url, {
    super.key,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.errorBuilder,
  }) : image = NetworkImage(url);

  final ImageProvider image;
  final BoxFit fit;

  /// Which part of a picture that does not fit stays in view.
  final Alignment alignment;
  final ImageErrorWidgetBuilder? errorBuilder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final box = constraints.biggest;
        final ratio = MediaQuery.devicePixelRatioOf(context);

        // An unbounded side means no target to decode to, and the full image
        // is used.
        return Image(
          image: box.isFinite && !box.isEmpty
              ? CoverSizedImage(
                  image,
                  width: max(1, (box.width * ratio).round()),
                  height: max(1, (box.height * ratio).round()),
                )
              : image,
          fit: fit,
          alignment: alignment,
          filterQuality: FilterQuality.medium,
          errorBuilder: errorBuilder,
        );
      },
    );
  }
}

/// Decodes a picture just large enough to fill a box of [width] x [height]
/// with nothing left over, whatever its proportions, and never larger than it
/// is on disk.
class CoverSizedImage extends ResizeImage {
  const CoverSizedImage(
    super.imageProvider, {
    required int super.width,
    required int super.height,
  });

  @override
  ImageStreamCompleter loadImage(
    ResizeImageKey key,
    ImageDecoderCallback decode,
  ) => super.loadImage(
    key,
    (buffer, {getTargetSize}) =>
        decode(buffer, getTargetSize: sizeFor),
  );

  /// Size to decode a picture of [sourceWidth] x [sourceHeight] at.
  ui.TargetImageSize sizeFor(int sourceWidth, int sourceHeight) {
    if (sourceWidth <= 0 || sourceHeight <= 0) {
      throw StateError('picture of $sourceWidth x $sourceHeight');
    }
    final scale = max(width! / sourceWidth, height! / sourceHeight);
    if (scale >= 1) {
      return ui.TargetImageSize(width: sourceWidth, height: sourceHeight);
    }
    return ui.TargetImageSize(
      width: (sourceWidth * scale).round(),
      height: (sourceHeight * scale).round(),
    );
  }
}
