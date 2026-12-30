import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_version.dart';
import '../../l10n/app_localizations.dart';
import '../../services/api_service.dart';
import '../../services/update_service.dart';
import '../../theme/hud_colors.dart';
import '../../theme/hud_text.dart';
import '../../theme/hud_widgets.dart';
import '../../utils/state_providers.dart';
import '../components/update_dialog.dart';
import 'settings_widgets.dart';

/// Language, theme, mod persistence and the update channel and check.
class GeneralSettingsPage extends ConsumerStatefulWidget {
  const GeneralSettingsPage({super.key});

  @override
  ConsumerState<GeneralSettingsPage> createState() => _GeneralSettingsPageState();
}

class _GeneralSettingsPageState extends ConsumerState<GeneralSettingsPage> {
  bool _loaded = false;
  String _selectedLanguage = 'en';
  bool _isUpdatingLanguage = false;
  bool _testChannel = false;
  bool _realSizeTiles = false;
  bool _checkingUpdate = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (!mounted || _loaded) return;
    final config = await ref.read(configServiceProvider.future);
    if (!mounted) return;
    setState(() {
      _selectedLanguage = config.language;
      _testChannel = config.testChannel;
      _realSizeTiles = config.realSizeTiles;
      _loaded = true;
    });
  }

  Future<void> _setTestChannel(bool value) async {
    if (!_loaded || value == _testChannel) return;
    setState(() => _testChannel = value);
    final config = await ref.read(configServiceProvider.future);
    if (await config.setTestChannel(value) || !mounted) return;
    setState(() => _testChannel = !value);
    showSettingsError(context, StateError('could not save Receive test builds'));
  }

  Future<void> _setDarkMode(bool value) async {
    ref.read(isDarkModeProvider.notifier).setValue(value);
    final config = await ref.read(configServiceProvider.future);
    if (await config.setTheme(value ? 'dark' : 'light') || !mounted) return;
    showSettingsError(context, StateError('could not save the look'));
  }

  Future<void> _setRealSizeTiles(bool value) async {
    if (!_loaded || value == _realSizeTiles) return;
    setState(() => _realSizeTiles = value);
    final config = await ref.read(configServiceProvider.future);
    if (await config.setRealSizeTiles(value) || !mounted) return;
    setState(() => _realSizeTiles = !value);
    showSettingsError(context, StateError('could not save the tile size'));
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    final loc = context.loc;
    final isDarkMode = ref.watch(isDarkModeProvider);
    if (loc.t('settings.sections.language').isEmpty) throw StateError('settings copy missing');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsSectionTitle(loc.t('settings.sections.language')),
        const SizedBox(height: 8),
        KeyedSubtree(
          key: const ValueKey('setting-language'),
          child: _buildLanguageSelector(loc),
        ),
        const SizedBox(height: 20),
        SettingsSectionTitle(loc.t('settings.sections.appearance')),
        const SizedBox(height: 8),
        SettingRow(
          key: const ValueKey('setting-dark_mode'),
          label: loc.t('settings.appearance.dark_mode'),
          trailing: HudSwitch(
            value: isDarkMode,
            onChanged: (value) => unawaited(_setDarkMode(value)),
          ),
        ),
        const SizedBox(height: 8),
        SettingRow(
          key: const ValueKey('setting-real_size_tiles'),
          label: loc.t('settings.appearance.real_size_tiles'),
          trailing: HudSwitch(
            value: _realSizeTiles,
            onChanged: (value) => unawaited(_setRealSizeTiles(value)),
          ),
        ),
        const SizedBox(height: 8),
        SettingNote(loc.t('settings.appearance.real_size_tiles_note')),
        const SizedBox(height: 20),
        const SettingsSectionTitle('Mod settings'),
        const SizedBox(height: 8),
        const PersistModSettingsRow(key: ValueKey('setting-persist_mod_settings')),
        const SizedBox(height: 20),
        const SettingsSectionTitle('Updates'),
        const SizedBox(height: 8),
        _testChannelRow(),
        const SizedBox(height: 12),
        KeyedSubtree(key: const ValueKey('setting-update_check'), child: _buildUpdateCheck()),
      ],
    );
  }

  Widget _testChannelRow() {
    if (!_loaded) throw StateError('test channel row before the config loaded');
    if (!mounted) throw StateError('test channel row built while unmounted');
    return Column(
      key: const ValueKey('setting-test_channel'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingRow(
          label: 'Receive test builds',
          trailing: HudSwitch(
            value: _testChannel,
            onChanged: (value) => unawaited(_setTestChannel(value)),
          ),
        ),
        const SizedBox(height: 8),
        const SettingNote(
          'Off by default, which means only stable releases. Enable to also receive prerelease dev builds published from the test branch. Dev builds are less tested and a stable release always supersedes them.',
        ),
      ],
    );
  }

  Widget _buildLanguageSelector(AppLocalizations loc) {
    if (!mounted) throw StateError('language row built while unmounted');
    if (_selectedLanguage.isEmpty) throw StateError('no language selected');
    final languageItems = {
      'en': loc.t('language_names.en'),
    };

    return SettingRow(
      label: loc.t('settings.language.label'),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: _selectedLanguage,
              isDense: true,
              elevation: 0,
              borderRadius: BorderRadius.zero,
              dropdownColor: HudColors.of(context).raised,
              icon: const Icon(Icons.expand_more_sharp, size: 16),
              style: HudText.body.copyWith(color: HudColors.of(context).text),
              onChanged: _isUpdatingLanguage
                  ? null
                  : (value) => _changeLanguage(value, loc),
              items: languageItems.entries
                  .map(
                    (entry) => DropdownMenuItem<String>(
                      value: entry.key,
                      child: Text(entry.value),
                    ),
                  )
                  .toList(),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _changeLanguage(String? languageCode, AppLocalizations loc) async {
    if (languageCode == null || languageCode == _selectedLanguage) {
      return;
    }

    setState(() {
      _selectedLanguage = languageCode;
      _isUpdatingLanguage = true;
    });

    ref.read(localeProvider.notifier).setValue(Locale(languageCode));

    try {
      await ApiService.setLanguage(languageCode);
      if (mounted) {
        final currentLoc = context.loc;
        final languageName = currentLoc.t('language_names.$languageCode');
        ScaffoldMessenger.of(context).showSnackBar(
          hudSnackBar(
            context,
            currentLoc.t('settings.language.changed', params: {'language': languageName}),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        final errorLoc = context.loc;
        ScaffoldMessenger.of(context).showSnackBar(
          hudSnackBar(
            context,
            errorLoc.t('settings.language.error', params: {'message': '$e'}),
            failed: true,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isUpdatingLanguage = false);
      }
    }
  }

  /// Version row with a manual check, so nobody has to restart the app to
  /// find out whether a release is waiting.
  Widget _buildUpdateCheck() {
    final result = ref.watch(updateCheckProvider);
    final colors = HudColors.of(context);

    final (String status, Color color) = switch (result?.availability) {
      null => ('Not checked yet', colors.muted),
      UpdateAvailability.upToDate => ('You are on the latest release', colors.muted),
      UpdateAvailability.available => (
        'Version ${result!.info!.version} is ready to install',
        colors.accent,
      ),
      UpdateAvailability.unsupported => (
        result!.error ?? 'This copy cannot update itself',
        colors.text,
      ),
      UpdateAvailability.failed => ('Check failed: ${result!.error}', colors.danger),
    };

    return HudBox(
      padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
      child: Row(
        children: [
          Expanded(child: _buildVersionStatus(status, color)),
          const SizedBox(width: 12),
          if (result?.hasUpdate ?? false)
            FilledButton(
              onPressed: () => UpdateDialog.show(context, result!),
              child: const Text('Install'),
            )
          else
            OutlinedButton(
              onPressed: _checkingUpdate ? null : _checkForUpdate,
              child: Text(_checkingUpdate ? 'Checking…' : 'Check for updates'),
            ),
        ],
      ),
    );
  }

  Widget _buildVersionStatus(String status, Color color) {
    if (status.isEmpty) throw ArgumentError.value(status, 'status', 'must not be empty');
    if (appVersion.isEmpty) throw StateError('no app version');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Installed version v$appVersion', style: HudText.title),
        const SizedBox(height: 2),
        Text(
          _checkingUpdate ? 'Checking…' : status,
          style: HudText.small.copyWith(color: color),
        ),
      ],
    );
  }

  Future<void> _checkForUpdate() async {
    setState(() => _checkingUpdate = true);
    try {
      final result = await UpdateService().check(
        includePrereleases: _testChannel,
      );
      if (!mounted) return;
      ref.read(updateCheckProvider.notifier).setValue(result);
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }
}
