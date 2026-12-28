/// Constants for the application
class AppConstants {
  // Private constructor to prevent instantiation
  AppConstants._();

  /// How long a press has to last before a mod tile can be dragged.
  static const Duration dragDelay = Duration(milliseconds: 500);

  static const Duration snackBarDuration = Duration(milliseconds: 800);

  // File Names
  static const List<String> imageFileNames = [
    'Preview.png',
    'preview.png',
    'thumbnail.png',
    'icon.png',
  ];
  static const String configFileName = 'config.json';

  // Window dimensions
  static const double minWindowWidth = 800;
  static const double minWindowHeight = 500;
  static const double defaultWindowWidth = 1400;
  static const double defaultWindowHeight = 900;
}
