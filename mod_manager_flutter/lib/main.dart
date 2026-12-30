import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';
import 'dart:io';
import 'core/constants.dart';
import 'games/game_registry.dart';
import 'packs/pack_store.dart';
import 'packs/packs_provider.dart';
import 'screens/instance_gate.dart';
import 'screens/mods_screen.dart';
import 'screens/settings/games_page.dart';
import 'screens/settings/settings_screen.dart';
import 'screens/settings/settings_widgets.dart';
import 'screens/welcome_screen.dart';
import 'screens/marketplace_screen.dart';
import 'utils/state_providers.dart';
import 'services/api_service.dart';
import 'core/app_version.dart';
import 'l10n/app_localizations.dart';
import 'screens/components/app_sidebar.dart';
import 'screens/components/resume_queue_dialog.dart';
import 'screens/components/title_bar.dart';
import 'screens/components/update_dialog.dart';
import 'services/app_log.dart';
import 'services/elevated_file_copy.dart';
import 'services/marketplace_queue_store.dart';
import 'services/nte_loader_task.dart';
import 'services/ui_stall_watchdog.dart';
import 'theme/hud_text.dart';
import 'theme/hud_theme.dart';
import 'theme/hud_widgets.dart';

Future<void> main(List<String> args) async {
  if (await _runElevatedTask(args)) exit(0);

  _initLogging();

  WidgetsFlutterBinding.ensureInitialized();
  HudText.registerLicenses();
  await _showWindow();

  // Ticks on the UI isolate: a late tick is proof the thread was blocked, and
  // by how long. That is the difference between "it froze once" and a number.
  UiStallWatchdog().start();

  runZonedGuarded(
    () => runApp(const InstanceGate(child: ProviderScope(child: MyApp()))),
    (error, stack) => AppLog.error('Uncaught error', error: error, stack: stack),
  );
}

/// Runs the file work an elevated copy of this executable was started for.
/// Returns false for a normal start.
Future<bool> _runElevatedTask(List<String> args) async {
  // Elevated helper: UAC re-runs this same executable so loader files can be
  // written into a game folder the user's own process is not allowed to touch.
  // It does the file work and exits, no window is ever created.
  final loaderTaskFile = NteLoaderTaskRunner.taskFileFromArgs(args);
  if (loaderTaskFile != null) {
    await NteLoaderTaskRunner.runFromTaskFile(loaderTaskFile);
    return true;
  }

  // Same idea for a repair: the app's own folder is usually under Program
  // Files, so putting a deleted file back needs administrator rights.
  final copyTaskFile = ElevatedFileCopy.taskFileFromArgs(args);
  if (copyTaskFile != null) {
    await ElevatedFileCopy.runFromTaskFile(copyTaskFile);
    return true;
  }
  return false;
}

void _initLogging() {
  AppLog.init();
  AppLog.echoToConsole = kDebugMode;
  AppLog.info(
    'Modlinq $appVersion starting',
    details: 'platform: ${Platform.operatingSystem} '
        '${Platform.operatingSystemVersion}\nlog: ${AppLog.filePath}',
  );

  // Everything the framework reports goes to the same file the user can hand
  // over. A stack trace that only ever reached a terminal helps nobody who
  // installed a packaged build.
  FlutterError.onError = (details) {
    AppLog.error(
      details.summary.toString(),
      error: details.exception,
      stack: details.stack,
    );
    FlutterError.presentError(details);
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    AppLog.error('Uncaught platform error', error: error, stack: stack);
    return true;
  };
}

Future<void> _showWindow() async {
  await windowManager.ensureInitialized();

  final windowOptions = WindowOptions(
    size: Size(
      AppConstants.defaultWindowWidth.toDouble(),
      AppConstants.defaultWindowHeight.toDouble(),
    ),
    minimumSize: Size(
      AppConstants.minWindowWidth.toDouble(),
      AppConstants.minWindowHeight.toDouble(),
    ),
    center: true,
    backgroundColor: Colors.transparent,
    skipTaskbar: false,
    titleBarStyle: TitleBarStyle.hidden,
  );

  unawaited(windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.show();
    await windowManager.focus();
  }));
}

class MyApp extends ConsumerStatefulWidget {
  const MyApp({super.key});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> {
  bool _isFirstRun = true;
  bool _isLoading = true;
  bool _hasCheckedFirstRun = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_hasCheckedFirstRun) {
      _hasCheckedFirstRun = true;
      unawaited(_checkFirstRun());
    }
  }

  Future<void> _checkFirstRun() async {
    await ApiService.initialize(container: ProviderScope.containerOf(context));
    if (!mounted) return;
    // Migration, leftover cleanup and pack downloads; the UI never waits.
    unawaited(ref.read(packsProvider.notifier).start());
    final isFirstRun = await ApiService.isFirstRun();
    if (mounted) {
      setState(() {
        _isFirstRun = isFirstRun;
        _isLoading = false;
      });
    }
  }

  void _onWelcomeComplete() async {
    await ApiService.completeFirstRun();
    setState(() {
      _isFirstRun = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = ref.watch(isDarkModeProvider);
    final locale = ref.watch(localeProvider);

    return MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('en')],
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      onGenerateTitle: (context) => context.loc.t('app.title'),
      home: _isLoading
          ? const Scaffold(body: HudLoading('Loading'))
          : (_isFirstRun
                ? WelcomeScreen(onComplete: _onWelcomeComplete)
                : const MainScreen()),
      debugShowCheckedModeBanner: false,
      theme: hudTheme(isDarkMode ? Brightness.dark : Brightness.light),
      themeAnimationStyle: AnimationStyle.noAnimation,
    );
  }
}

class MainScreen extends ConsumerStatefulWidget {
  const MainScreen({super.key});

  @override
  ConsumerState<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends ConsumerState<MainScreen> with WindowListener {
  bool _migrationNoticeShown = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    // Fires right away too: the start-up pass may finish before this screen.
    ref.listenManual(packsProvider, _onPacksChanged, fireImmediately: true);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final config = await ApiService.getConfigService();
      if (!mounted) return;

      final result = await UpdateDialog.maybeShow(
        context,
        testChannel: config.testChannel,
      );
      if (mounted) ref.read(updateCheckProvider.notifier).setValue(result);

      // After the update question, so two dialogs never fight over the screen
      // on the first frame.
      if (!mounted) return;
      await ResumeQueueDialog.maybeShow(
        context,
        store: MarketplaceQueueStore(config),
        queue: ref.read(marketplaceQueueProvider),
      );
    });
  }

  void _onPacksChanged(PacksState? previous, PacksState next) {
    if (!next.ready || !mounted) return;
    if (next.statuses.length > GameRegistry.modules.length) throw StateError('unknown games in pack state');

    // An updated pack brings new pictures under the old file names.
    final updated = next.statuses.entries.any(
      (entry) =>
          entry.value.state == PackState.ok &&
          previous?.statuses[entry.key]?.state == PackState.outdated,
    );
    if (updated) {
      imageCache.clear();
      imageCache.clearLiveImages();
    }

    if (next.migrated && !_migrationNoticeShown) {
      _migrationNoticeShown = true;
      final names = [
        for (final entry in next.statuses.entries)
          if (entry.value.state != PackState.ok) GameRegistry.byKey(entry.key)?.displayName ?? entry.key,
      ];
      if (names.isNotEmpty) {
        // After this frame: the listener can fire while the tree is building.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            hudSnackBar(context, 'Downloading game files for ${names.join(', ')}'),
          );
        });
      }
    }

    if (next.needsGamePick(previous, ref.read(selectedGameProvider).key)) {
      unawaited(_selectInstalledGame());
    }
  }

  /// Moves the selection onto an installed game: the stored one when it is
  /// installed, else the first.
  Future<void> _selectInstalledGame() async {
    final config = await ApiService.getConfigService();
    final installed = GameRegistry.installed(config);
    if (installed.isEmpty || !mounted) return;
    if (installed.length > GameRegistry.modules.length) throw StateError('more games installed than exist');

    var target = installed.first;
    for (final module in installed) {
      if (module.key == config.currentGame) target = module;
    }
    if (ref.read(selectedGameProvider) != target.type) await ApiService.setCurrentGame(target.type);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  /// The window is already going away when this arrives, so closing it again
  /// would touch a dead window and crash on the way out.
  @override
  void onWindowClose() => exit(0);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          const TitleBar(),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const AppSidebar(),
                Expanded(child: _buildContent(ref.watch(tabIndexProvider))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(int currentTab) {
    // No game yet: the mods and marketplace tabs have nothing to show, so
    // they offer the games instead. Settings stays reachable.
    final noGames = ref.watch(packsProvider.select((packs) => packs.noGames));
    if (noGames && currentTab != 2) {
      return const SettingsPageFrame(
        title: 'Games',
        lead: GamesSettingsPage.lead,
        child: GamesSettingsPage(),
      );
    }

    return switch (currentTab) {
      0 => const ModsScreen(),
      1 => const MarketplaceScreen(),
      _ => const SettingsScreen(),
    };
  }
}
