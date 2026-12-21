import '../models/game_type.dart';
import '../services/config_service.dart';
import 'deadlock/deadlock_module.dart';
import 'endfield/endfield_module.dart';
import 'game_module.dart';
import 'nte_module.dart';
import 'silver_palace/silver_palace_module.dart';
import 'wuwa_module.dart';
import 'zzz_module.dart';

/// The list of supported games.
///
/// This is the only place that knows every game. Screens read modules from
/// here, so adding a game is one entry plus its module file.
class GameRegistry {
  const GameRegistry._();

  static const List<GameModule> modules = [
    ZzzModule(),
    WuwaModule(),
    NteModule(),
    DeadlockModule(),
    SilverPalaceModule(),
    EndfieldModule(),
  ];

  static GameModule of(GameType type) =>
      modules.firstWhere((module) => module.type == type);

  static GameModule? byKey(String key) {
    for (final module in modules) {
      if (module.key == key) return module;
    }
    return null;
  }

  /// The games the user picked, in registry order. Empty until a choice is
  /// stored, so nothing is listed that the user never asked for.
  static List<GameModule> installed(ConfigService config) {
    final keys = config.installedGames;
    if (keys == null || keys.isEmpty) return const [];
    if (keys.length > 64) throw StateError('installed_games has ${keys.length} entries');

    final picked = <GameModule>[];
    for (final module in modules) {
      if (keys.contains(module.key)) picked.add(module);
    }
    return picked;
  }

  /// Where the selection goes once [removed] is gone: the first other
  /// installed game, or null when none is left.
  static GameType? fallbackGame(ConfigService config, GameType removed) {
    final remaining = installed(config);
    if (remaining.length > modules.length) throw StateError('more games installed than exist');

    for (final module in remaining) {
      if (module.type != removed) return module.type;
    }
    return null;
  }
}
