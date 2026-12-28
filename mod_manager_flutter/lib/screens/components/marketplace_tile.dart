import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../services/gamebanana_client.dart';
import '../../services/marketplace_queue.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_theme.dart';
import '../../theme/hud_widgets.dart';
import '../../theme/pixel_border.dart';
import 'mod_cover_image.dart';
import 'pack_health_bar.dart';

/// One mod of the catalogue: cover, name, author, and its install button.
class MarketplaceTile extends StatelessWidget {
  /// Wide enough for a cover that shows what the mod does and for two lines of
  /// name.
  static const double maxWidth = 300;

  /// 16:9 at the widest column, with the texts and the button below. A whole
  /// number, or the outlines blur.
  static const double height = 269;

  final GameBananaMod mod;
  final bool installed;
  final VoidCallback onOpen;
  final Widget action;

  const MarketplaceTile({
    super.key,
    required this.mod,
    required this.installed,
    required this.onOpen,
    required this.action,
  });

  @override
  Widget build(BuildContext context) {
    final colors = HudColors.of(context);
    if (mod.id <= 0) throw ArgumentError.value(mod.id, 'mod');
    return HudTile(
      onPressed: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _cover(colors)),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 7, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 32,
                  child: Text(
                    mod.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: HudText.button,
                  ),
                ),
                const SizedBox(height: 2),
                _byline(colors),
                const SizedBox(height: 7),
                action,
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cover(HudColors colors) {
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(
          color: colors.control,
          child: MarketplaceArt(url: mod.thumbnailUrl),
        ),
        Positioned(
          left: 6,
          top: 6,
          right: 6,
          child: MarketplaceMarks(mod: mod, installed: installed),
        ),
      ],
    );
  }

  Widget _byline(HudColors colors) {
    final quiet = HudText.note.copyWith(color: colors.muted);
    return Row(
      children: [
        Expanded(
          child: Text(
            mod.author,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: quiet,
          ),
        ),
        if (mod.likes > 0) ...[
          const SizedBox(width: 8),
          Icon(Icons.favorite_sharp, size: 10, color: colors.muted),
          const SizedBox(width: 4),
          Text(
            '${mod.likes}',
            style: HudText.mono.copyWith(color: quiet.color),
          ),
        ],
      ],
    );
  }
}

/// A picture from GameBanana, or a sign that there is none.
class MarketplaceArt extends StatelessWidget {
  final String? url;
  final BoxFit fit;

  const MarketplaceArt({super.key, required this.url, this.fit = BoxFit.cover});

  @override
  Widget build(BuildContext context) {
    final none = Icon(
      Icons.image_not_supported_sharp,
      size: 20,
      color: HudColors.of(context).line,
    );
    final url = this.url;
    if (url == null || url.isEmpty) return none;
    return ModCoverImage.network(
      url,
      fit: fit,
      errorBuilder: (_, _, _) => none,
    );
  }
}

/// What a cover has to say about its mod: in the library already, 18+.
class MarketplaceMarks extends StatelessWidget {
  final GameBananaMod mod;
  final bool installed;

  const MarketplaceMarks({
    super.key,
    required this.mod,
    required this.installed,
  });

  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (installed) const HudBadge('Installed'),
      const Spacer(),
      if (mod.isAdult) const HudBadge('18+', tone: HudTone.warning),
    ],
  );
}

/// Install, its progress, or another try: whatever comes next for [mod].
class MarketplaceInstallButton extends StatelessWidget {
  final GameBananaMod mod;
  final String gameKey;
  final MarketplaceQueue queue;

  /// GameBanana ids in the library.
  final ValueListenable<Set<String>> installed;

  /// Null while there is no folder to install into.
  final VoidCallback? onInstall;
  final ValueChanged<MarketplaceJob> onRetry;
  final bool primary;

  const MarketplaceInstallButton({
    super.key,
    required this.mod,
    required this.gameKey,
    required this.queue,
    required this.installed,
    required this.onInstall,
    required this.onRetry,
    this.primary = false,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([queue, installed]),
    builder: (context, _) => _button(context, queue.jobFor(mod.id, gameKey)),
  );

  Widget _button(BuildContext context, MarketplaceJob? job) {
    if (gameKey.isEmpty) throw ArgumentError.value(gameKey, 'gameKey');
    if (job != null && !job.isFinished) return _running(job);
    if (job != null && job.status == MarketplaceJobStatus.failed) {
      return OutlinedButton(
        style: hudDangerButton(context),
        onPressed: () => onRetry(job),
        child: const Text('Failed, try again'),
      );
    }
    if (installed.value.contains('${mod.id}')) {
      return OutlinedButton(
        onPressed: onInstall,
        child: const Text('Reinstall'),
      );
    }
    final label = Text(mod.hasFiles ? 'Install' : 'No files');
    final press = mod.hasFiles ? onInstall : null;
    if (primary) return FilledButton(onPressed: press, child: label);
    return OutlinedButton(onPressed: press, child: label);
  }

  static Widget _running(MarketplaceJob job) {
    final progress = job.progress;
    if (job.status == MarketplaceJobStatus.queued || progress == null) {
      final queued = job.status == MarketplaceJobStatus.queued;
      return OutlinedButton(
        onPressed: null,
        child: Text(queued ? 'Queued' : 'Installing…'),
      );
    }
    return SizedBox(
      height: hudControlHeight,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          PackHealthBar(
            value: progress.clamp(0, 1),
            label: 'Download',
            segments: 12,
          ),
          Text('${(progress * 100).round()}%', style: HudText.mono),
        ],
      ),
    );
  }
}

/// Outline of a picture that stands on its own.
class MarketplaceFrame extends StatelessWidget {
  final Widget child;

  const MarketplaceFrame({super.key, required this.child});

  @override
  Widget build(BuildContext context) => HudBox(
    padding: const EdgeInsets.all(PixelBorder.width),
    fill: HudColors.of(context).control,
    child: child,
  );
}
