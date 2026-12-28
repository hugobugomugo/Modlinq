import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

/// Text styles without a colour: only the widget knows what it sits on.
///
/// Line heights are whole pixels, so outlines next to text stay sharp.
/// Silkscreen draws small letters as capitals, so its text is written in
/// normal case. Its sprites are an eighth of the font size: at 16 px one of
/// them is as wide as an outline.
abstract final class HudText {
  static const String pixelFamily = 'Silkscreen';
  static const String sansFamily = 'IBM Plex Sans';
  static const String monoFamily = 'IBM Plex Mono';

  /// Page and dialog titles.
  static const TextStyle heading = TextStyle(
    fontFamily: pixelFamily,
    fontWeight: FontWeight.w400,
    fontSize: 16,
    height: 20 / 16,
    letterSpacing: 0,
  );

  /// Names of groups, counters, game codes.
  static const TextStyle label = TextStyle(
    fontFamily: pixelFamily,
    fontWeight: FontWeight.w400,
    fontSize: 10,
    height: 12 / 10,
    letterSpacing: 0,
  );

  /// States and flags on tiles.
  static const TextStyle meta = TextStyle(
    fontFamily: pixelFamily,
    fontWeight: FontWeight.w400,
    fontSize: 9,
    height: 12 / 9,
    letterSpacing: 0,
  );

  static const TextStyle body = TextStyle(
    fontFamily: sansFamily,
    fontSize: 13,
    height: 18 / 13,
    letterSpacing: 0,
  );

  static const TextStyle title = TextStyle(
    fontFamily: sansFamily,
    fontSize: 13,
    height: 18 / 13,
    letterSpacing: 0,
    fontWeight: FontWeight.w600,
  );

  static const TextStyle button = TextStyle(
    fontFamily: sansFamily,
    fontSize: 12,
    height: 16 / 12,
    letterSpacing: 0,
    fontWeight: FontWeight.w500,
  );

  static const TextStyle small = TextStyle(
    fontFamily: sansFamily,
    fontSize: 12,
    height: 16 / 12,
    letterSpacing: 0,
  );

  static const TextStyle note = TextStyle(
    fontFamily: sansFamily,
    fontSize: 11,
    height: 14 / 11,
    letterSpacing: 0,
  );

  /// Paths, ids and numbers.
  static const TextStyle mono = TextStyle(
    fontFamily: monoFamily,
    fontSize: 11,
    height: 14 / 11,
    letterSpacing: 0,
  );

  /// Puts the licences of the bundled fonts into Flutter's licence list.
  static void registerLicenses() {
    LicenseRegistry.addLicense(() async* {
      const files = {
        'IBM Plex': 'assets/fonts/IBMPlex-OFL.txt',
        'Silkscreen': 'assets/fonts/Silkscreen-OFL.txt',
      };
      for (final entry in files.entries) {
        final text = await rootBundle.loadString(entry.value);
        yield LicenseEntryWithLineBreaks([entry.key], text);
      }
    });
  }
}
