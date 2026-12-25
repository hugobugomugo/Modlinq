import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_version.dart';
import '../../l10n/app_localizations.dart';
import '../../services/api_service.dart';
import '../../services/update_service.dart';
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
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    final loc = context.loc;
    final isDarkMode = ref.watch(isDarkModeProvider);
    if (loc.t('settings.sections.language').isEmpty) throw StateError('settings copy missing');

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsSectionTitle(loc.t('settings.sections.language')),
        const SizedBox(height: 16),
        KeyedSubtree(
          key: const ValueKey('setting-language'),
          child: _buildLanguageSelector(loc, isDarkMode),
        ),
        const SizedBox(height: 24),
        SettingsSectionTitle(loc.t('settings.sections.appearance')),
        const SizedBox(height: 16),
        SettingRow(
          key: const ValueKey('setting-dark_mode'),
          label: loc.t('settings.appearance.dark_mode'),
          trailing: Switch(
            value: isDarkMode,
            onChanged: (value) => ref.read(isDarkModeProvider.notifier).setValue(value),
            activeThumbColor: const Color(0xFF0EA5E9),
          ),
        ),
        const SizedBox(height: 16),
        SettingRow(
          key: const ValueKey('setting-real_size_tiles'),
          label: loc.t('settings.appearance.real_size_tiles'),
          trailing: Switch(
            value: _realSizeTiles,
            onChanged: (value) => unawaited(_setRealSizeTiles(value)),
            activeThumbColor: const Color(0xFF0EA5E9),
          ),
        ),
        const SizedBox(height: 8),
        SettingNote(loc.t('settings.appearance.real_size_tiles_note')),
        const SizedBox(height: 24),
        const SettingsSectionTitle('Mod Settings Persistence'),
        const SizedBox(height: 16),
        const PersistModSettingsRow(key: ValueKey('setting-persist_mod_settings')),
        const SizedBox(height: 24),
        const SettingsSectionTitle('Updates'),
        const SizedBox(height: 16),
        _testChannelRow(),
        const SizedBox(height: 20),
        KeyedSubtree(key: const ValueKey('setting-update_check'), child: _buildUpdateCheck(isDarkMode)),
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
          trailing: Switch(value: _testChannel, onChanged: (value) => unawaited(_setTestChannel(value))),
        ),
        const SizedBox(height: 8),
        const SettingNote(
          'Off by default, which means only stable releases. Enable to also receive prerelease dev builds published from the test branch. Dev builds are less tested and a stable release always supersedes them.',
        ),
      ],
    );
  }

  Widget _buildLanguageSelector(AppLocalizations loc, bool isDarkMode) {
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
          if (_isUpdatingLanguage) ...[
            const SizedBox(width: 12),
            SizedBox(
              width: 16,
              height: 16,
              child: const CircularProgressIndicator(strokeWidth: 2),
            ),
          ],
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
          SnackBar(
            content: Text(
              currentLoc.t(
                'settings.language.changed',
                params: {'language': languageName},
              ),
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        final errorLoc = context.loc;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              errorLoc.t(
                'settings.language.error',
                params: {'message': '$e'},
              ),
            ),
            backgroundColor: Colors.red,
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
  Widget _buildUpdateCheck(bool isDarkMode) {
    final result = ref.watch(updateCheckProvider);

    final (String status, Color color) = switch (result?.availability) {
      null => ('Not checked yet', Colors.grey.shade600),
      UpdateAvailability.upToDate => ('You are on the latest release', Colors.green.shade600),
      UpdateAvailability.available => (
        'Version ${result!.info!.version} is ready to install',
        const Color(0xFF38BDF8),
      ),
      UpdateAvailability.unsupported => (
        result!.error ?? 'This copy cannot update itself',
        Colors.orange.shade600,
      ),
      UpdateAvailability.failed => (
        'Check failed: ${result!.error}',
        Colors.red.shade400,
      ),
    };

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDarkMode
            ? Colors.white.withValues(alpha: 0.03)
            : Colors.black.withValues(alpha: 0.02),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDarkMode
              ? Colors.white.withValues(alpha: 0.07)
              : Colors.black.withValues(alpha: 0.05),
        ),
      ),
      child: Row(
        children: [
          Expanded(child: _buildVersionStatus(status, color, isDarkMode)),
          const SizedBox(width: 12),
          if (result?.hasUpdate ?? false)
            ElevatedButton.icon(
              onPressed: () => UpdateDialog.show(context, result!),
              icon: const Icon(Icons.download_rounded, size: 16),
              label: const Text('Install'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0EA5E9),
                foregroundColor: Colors.white,
              ),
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

  Widget _buildVersionStatus(String status, Color color, bool isDarkMode) {
    if (status.isEmpty) throw ArgumentError.value(status, 'status', 'must not be empty');
    if (appVersion.isEmpty) throw StateError('no app version');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Installed version v$appVersion',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: isDarkMode ? Colors.grey[200] : Colors.grey[800],
          ),
        ),
        const SizedBox(height: 4),
        Text(
          _checkingUpdate ? 'Checking…' : status,
          style: TextStyle(fontSize: 12, color: color, height: 1.4),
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
