import '../../models/game_type.dart';
import '../../services/config_service.dart';
import '../game_module.dart';

class SilverPalaceModule extends GameModule {
  const SilverPalaceModule();

  @override
  GameType get type => GameType.silverPalace;

  @override
  String get shortLabel => 'SP';

  @override
  String get displayName => 'Silver Palace';

  @override
  int get marketplaceGameId => 24145;

  /// Pak mods copied into `Content/Paks/~mods`. Unlike NTE and Deadlock the
  /// game reads them without a loader or patched config.
  @override
  GameCaps get caps => const GameCaps(usesPakMods: true);

  @override
  bool isConfigured(ConfigService config) =>
      (config.gamePathOf(key) ?? '').isNotEmpty;
}
