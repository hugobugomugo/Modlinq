import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_staggered_animations/flutter_staggered_animations.dart';
import 'package:window_manager/window_manager.dart';
import 'dart:io';
import 'core/constants.dart';
import 'screens/mods_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/welcome_screen.dart';
import 'screens/marketplace_screen.dart';
import 'utils/state_providers.dart';
import 'services/api_service.dart';
import 'core/app_version.dart';
import 'l10n/app_localizations.dart';
import 'screens/components/game_rail_sidebar.dart';
import 'screens/components/resume_queue_dialog.dart';
import 'screens/components/update_dialog.dart';
import 'services/app_log.dart';
import 'services/elevated_file_copy.dart';
import 'services/marketplace_queue_store.dart';
import 'services/nte_loader_task.dart';
import 'services/ui_stall_watchdog.dart';

Future<void> main(List<String> args) async {
  if (await _runElevatedTask(args)) exit(0);

  _initLogging();

  WidgetsFlutterBinding.ensureInitialized();
  await _showWindow();

  // Ticks on the UI isolate: a late tick is proof the thread was blocked, and
  // by how long. That is the difference between "it froze once" and a number.
  UiStallWatchdog().start();

  runZonedGuarded(
    () => runApp(const ProviderScope(child: MyApp())),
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
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : (_isFirstRun
                ? WelcomeScreen(onComplete: _onWelcomeComplete)
                : const MainScreen()),
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0EA5E9),
          brightness: isDarkMode ? Brightness.dark : Brightness.light,
        ),
        useMaterial3: true,
        scaffoldBackgroundColor: isDarkMode
            ? const Color(0xFF0F0F0F)
            : const Color(0xFFF5F5F5),
        cardColor: isDarkMode ? const Color(0xFF1A1A1A) : Colors.white,
        primarySwatch: MaterialColor(0xFF0EA5E9, <int, Color>{
          50: const Color(0xFFE0F7FA),
          100: const Color(0xFFB3ECF2),
          200: const Color(0xFF80E0EA),
          300: const Color(0xFF4DD4E2),
          400: const Color(0xFF26C9DA),
          500: const Color(0xFF0EA5E9),
          600: const Color(0xFF0C94D1),
          700: const Color(0xFF0A82B9),
          800: const Color(0xFF0870A1),
          900: const Color(0xFF064E89),
        }),
        brightness: isDarkMode ? Brightness.dark : Brightness.light,
        cardTheme: CardThemeData(
          elevation: isDarkMode ? 8 : 4,
          shadowColor: isDarkMode
              ? Colors.black.withValues(alpha: 0.3)
              : Colors.black.withValues(alpha: 0.1),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            elevation: 4,
            shadowColor: const Color(0xFF0EA5E9).withValues(alpha: 0.3),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(
              color: isDarkMode
                  ? Colors.white.withValues(alpha: 0.1)
                  : Colors.black.withValues(alpha: 0.1),
            ),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(
              color: isDarkMode
                  ? Colors.white.withValues(alpha: 0.1)
                  : Colors.black.withValues(alpha: 0.1),
            ),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: Color(0xFF0EA5E9), width: 2),
          ),
        ),
      ),
    );
  }
}

class MainScreen extends ConsumerStatefulWidget {
  const MainScreen({super.key});

  @override
  ConsumerState<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends ConsumerState<MainScreen>
    with TickerProviderStateMixin, WindowListener {
  late AnimationController _logoAnimationController;
  late AnimationController _sidebarAnimationController;
  late Animation<double> _logoScaleAnimation;
  late Animation<double> _logoRotationAnimation;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);

    _logoAnimationController = AnimationController(
      duration: const Duration(milliseconds: 2000),
      vsync: this,
    );
    _sidebarAnimationController = AnimationController(
      duration: const Duration(milliseconds: 300),
      vsync: this,
    );

    _logoScaleAnimation = Tween<double>(begin: 0.8, end: 1.0).animate(
      CurvedAnimation(
        parent: _logoAnimationController,
        curve: Curves.elasticOut,
      ),
    );

    _logoRotationAnimation = Tween<double>(begin: 0.0, end: 0.1).animate(
      CurvedAnimation(
        parent: _logoAnimationController,
        curve: Curves.easeInOut,
      ),
    );

    unawaited(_logoAnimationController.forward());
    unawaited(_sidebarAnimationController.forward());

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

  @override
  void dispose() {
    windowManager.removeListener(this);
    _logoAnimationController.dispose();
    _sidebarAnimationController.dispose();
    super.dispose();
  }

  @override
  void onWindowClose() async {
    await windowManager.destroy();
    exit(0);
  }

  @override
  void onWindowEvent(String eventName) {
    if (eventName == 'close') {
      onWindowClose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentTab = ref.watch(tabIndexProvider);
    final isDarkMode = ref.watch(isDarkModeProvider);
    final isSidebarCollapsed = ref.watch(sidebarCollapsedProvider);
    final selectedGame = ref.watch(selectedGameProvider);
    final loc = context.loc;

    return Scaffold(
      body: Column(
        children: [
          // Custom title bar
          _buildCustomTitleBar(context, isDarkMode),
          // Main content
          Expanded(
            child: Row(
              children: [
                // Game rail: one tile per game, grows downwards
                const GameRailSidebar(),
                // Sidebar
                SlideTransition(
                  position:
                      Tween<Offset>(
                        begin: const Offset(-1, 0),
                        end: Offset.zero,
                      ).animate(
                        CurvedAnimation(
                          parent: _sidebarAnimationController,
                          curve: Curves.easeOutCubic,
                        ),
                      ),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    curve: Curves.easeInOut,
                    width: isSidebarCollapsed ? 80 : 220,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: isDarkMode
                            ? [const Color(0xFF1A1A1A), const Color(0xFF0F0F0F)]
                            : [Colors.white, const Color(0xFFFAFAFA)],
                      ),
                      border: Border(
                        right: BorderSide(
                          color: isDarkMode
                              ? Colors.white.withValues(alpha: 0.05)
                              : Colors.black.withValues(alpha: 0.03),
                          width: 1,
                        ),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: isDarkMode
                              ? Colors.black.withValues(alpha: 0.3)
                              : Colors.black.withValues(alpha: 0.05),
                          blurRadius: 15,
                          offset: const Offset(2, 0),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        const SizedBox(height: 24),
                        // Toggle button
                        Align(
                          alignment: isSidebarCollapsed
                              ? Alignment.center
                              : Alignment.centerRight,
                          child: Padding(
                            padding: EdgeInsets.only(
                              right: isSidebarCollapsed ? 0 : 16,
                            ),
                            child: IconButton(
                              icon: Icon(
                                isSidebarCollapsed
                                    ? Icons.menu
                                    : Icons.menu_open,
                                color: Colors.grey[600],
                              ),
                              onPressed: () {
                                ref
                                        .read(sidebarCollapsedProvider.notifier)
                                        .setValue(!isSidebarCollapsed);
                              },
                              tooltip: isSidebarCollapsed
                                  ? loc.t('navigation.expand')
                                  : loc.t('navigation.collapse'),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        // Logo/Title with gradient
                        if (!isSidebarCollapsed) ...[
                          AnimatedBuilder(
                            animation: _logoScaleAnimation,
                            builder: (context, child) {
                              return Transform.scale(
                                scale: _logoScaleAnimation.value,
                                child: Transform.rotate(
                                  angle: _logoRotationAnimation.value,
                                  child: Container(
                                    padding: const EdgeInsets.all(16),
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        colors: [
                                          Color(0xFF0EA5E9),
                                          Color(0xFF06B6D4),
                                        ],
                                      ),
                                      borderRadius: BorderRadius.circular(16),
                                      boxShadow: [
                                        BoxShadow(
                                          color: const Color(
                                            0xFF0EA5E9,
                                          ).withValues(alpha: 0.3),
                                          blurRadius: 15,
                                          spreadRadius: 2,
                                        ),
                                      ],
                                    ),
                                    child: const Icon(
                                      Icons.games,
                                      color: Colors.white,
                                      size: 32,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: 16),
                          ShaderMask(
                            shaderCallback: (bounds) => const LinearGradient(
                              colors: [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
                            ).createShader(bounds),
                            child: Text(
                              selectedGame.shortLabel,
                              style: const TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -1,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            loc.t('app.brand_subtitle'),
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.grey[500],
                              fontWeight: FontWeight.w500,
                              letterSpacing: 1,
                            ),
                          ),
                          const SizedBox(height: 40),
                        ] else ...[
                          const SizedBox(height: 20),
                        ],
                        // The game switcher moved into the rail on the far
                        // left, which scrolls instead of squeezing every game
                        // into one row.
                        const SizedBox(height: 8),
                        // Navigation
                        AnimationLimiter(
                          child: Column(
                            children: AnimationConfiguration.toStaggeredList(
                              duration: const Duration(milliseconds: 375),
                              childAnimationBuilder: (widget) => SlideAnimation(
                                horizontalOffset: 50.0,
                                child: FadeInAnimation(child: widget),
                              ),
                              children: [
                                _buildNavItem(
                                  context: context,
                                  icon: Icons.dashboard_rounded,
                                  label: loc.t('navigation.mods'),
                                  isActive: currentTab == 0,
                                  onTap: () => ref
                                      .read(tabIndexProvider.notifier)
                                      .setValue(0),
                                ),
                                const SizedBox(height: 8),
                                _buildNavItem(
                                  context: context,
                                  icon: Icons.store_mall_directory_rounded,
                                  label: loc.t('navigation.marketplace'),
                                  isActive: currentTab == 1,
                                  onTap: () => ref
                                      .read(tabIndexProvider.notifier)
                                      .setValue(1),
                                ),
                                const SizedBox(height: 8),
                                _buildNavItem(
                                  context: context,
                                  icon: Icons.settings_rounded,
                                  label: loc.t('navigation.settings'),
                                  isActive: currentTab == 2,
                                  onTap: () => ref
                                      .read(tabIndexProvider.notifier)
                                      .setValue(2),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const Spacer(),
                        // Footer with version badge, doubles as the update
                        // entry point once a check found something
                        if (!isSidebarCollapsed)
                          Padding(
                            padding: const EdgeInsets.all(20),
                            child: _buildVersionBadge(context, isDarkMode),
                          ),
                      ],
                    ),
                  ),
                ),
                // Content
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    transitionBuilder:
                        (Widget child, Animation<double> animation) {
                          return SlideTransition(
                            position:
                                Tween<Offset>(
                                  begin: const Offset(1.0, 0.0),
                                  end: Offset.zero,
                                ).animate(
                                  CurvedAnimation(
                                    parent: animation,
                                    curve: Curves.easeInOut,
                                  ),
                                ),
                            child: child,
                          );
                        },
                    child: switch (currentTab) {
                      0 => const ModsScreen(key: ValueKey('mods')),
                      1 => const MarketplaceScreen(
                        key: ValueKey('marketplace'),
                      ),
                      _ => const SettingsScreen(key: ValueKey('settings')),
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Shows the running version, and turns into a one-click update button when
  /// the last check found a newer release.
  Widget _buildVersionBadge(BuildContext context, bool isDarkMode) {
    final update = ref.watch(updateCheckProvider);
    final hasUpdate = update?.hasUpdate ?? false;

    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        gradient: hasUpdate
            ? const LinearGradient(colors: [Color(0xFF0EA5E9), Color(0xFF06B6D4)])
            : null,
        color: hasUpdate
            ? null
            : isDarkMode
            ? Colors.white.withValues(alpha: 0.05)
            : Colors.black.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: hasUpdate
              ? Colors.transparent
              : isDarkMode
              ? Colors.white.withValues(alpha: 0.1)
              : Colors.black.withValues(alpha: 0.05),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasUpdate) ...[
            const Icon(Icons.download_rounded, size: 13, color: Colors.white),
            const SizedBox(width: 6),
          ],
          Text(
            hasUpdate ? 'v${update!.info!.version} laden' : 'v$appVersion',
            style: TextStyle(
              fontSize: 11,
              color: hasUpdate ? Colors.white : Colors.grey[500],
              fontWeight: hasUpdate ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );

    if (!hasUpdate) return badge;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: () => UpdateDialog.show(context, update!),
        child: badge,
      ),
    );
  }

  Widget _buildCustomTitleBar(BuildContext context, bool isDarkMode) {
    return DragToMoveArea(
      child: Container(
        height: 45,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDarkMode
                ? [
                    const Color(0xFF1A1A1A).withValues(alpha: 0.95),
                    const Color(0xFF0F0F0F).withValues(alpha: 0.95),
                  ]
                : [
                    Colors.white.withValues(alpha: 0.95),
                    const Color(0xFFF5F5F5).withValues(alpha: 0.95),
                  ],
          ),
          border: Border(
            bottom: BorderSide(
              color: isDarkMode
                  ? Colors.white.withValues(alpha: 0.05)
                  : Colors.black.withValues(alpha: 0.03),
              width: 1,
            ),
          ),
          boxShadow: [
            BoxShadow(
              color: isDarkMode
                  ? Colors.black.withValues(alpha: 0.3)
                  : Colors.black.withValues(alpha: 0.05),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            const SizedBox(width: 20),
            // App icon/logo with gradient
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
                ),
                borderRadius: BorderRadius.circular(6),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF0EA5E9).withValues(alpha: 0.3),
                    blurRadius: 8,
                    spreadRadius: 1,
                  ),
                ],
              ),
              child: const Icon(Icons.style, color: Colors.white, size: 14),
            ),
            const SizedBox(width: 12),
            // App title with gradient text
            ShaderMask(
              shaderCallback: (bounds) => const LinearGradient(
                colors: [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
              ).createShader(bounds),
              child: Text(
                context.loc.t('app.title'),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                  letterSpacing: 0.3,
                ),
              ),
            ),
            const Spacer(),
            // Window controls
            _buildWindowButton(
              icon: Icons.remove,
              onPressed: () async {
                await windowManager.minimize();
              },
              isDarkMode: isDarkMode,
            ),
            _buildWindowButton(
              icon: Icons.crop_square,
              onPressed: () async {
                bool isMaximized = await windowManager.isMaximized();
                if (isMaximized) {
                  await windowManager.unmaximize();
                } else {
                  await windowManager.maximize();
                }
              },
              isDarkMode: isDarkMode,
            ),
            _buildWindowButton(
              icon: Icons.close,
              onPressed: () async {
                await windowManager.close();
              },
              isDarkMode: isDarkMode,
              isClose: true,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWindowButton({
    required IconData icon,
    required VoidCallback onPressed,
    required bool isDarkMode,
    bool isClose = false,
  }) {
    return SizedBox(
      width: 46,
      height: 40,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          hoverColor: isClose
              ? Colors.red.withValues(alpha: 0.8)
              : (isDarkMode
                    ? Colors.white.withValues(alpha: 0.1)
                    : Colors.black.withValues(alpha: 0.05)),
          child: Icon(
            icon,
            size: 16,
            color: isDarkMode
                ? Colors.white.withValues(alpha: 0.7)
                : Colors.black.withValues(alpha: 0.7),
          ),
        ),
      ),
    );
  }

  Widget _buildNavItem({
    required BuildContext context,
    required IconData icon,
    required String label,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    final isSidebarCollapsed = ref.watch(sidebarCollapsedProvider);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Tooltip(
        message: isSidebarCollapsed ? label : '',
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(12),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                padding: EdgeInsets.symmetric(
                  horizontal: isSidebarCollapsed ? 12 : 16,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  gradient: isActive
                      ? const LinearGradient(
                          colors: [Color(0xFF0EA5E9), Color(0xFF06B6D4)],
                        )
                      : null,
                  color: isActive ? null : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: isActive
                      ? [
                          BoxShadow(
                            color: const Color(0xFF0EA5E9).withValues(alpha: 0.4),
                            blurRadius: 12,
                            spreadRadius: 1,
                            offset: const Offset(0, 4),
                          ),
                        ]
                      : null,
                ),
                child: Row(
                  mainAxisAlignment: isSidebarCollapsed
                      ? MainAxisAlignment.center
                      : MainAxisAlignment.start,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      child: AnimatedScale(
                        scale: isActive ? 1.1 : 1.0,
                        duration: const Duration(milliseconds: 200),
                        child: Icon(
                          icon,
                          size: 22,
                          color: isActive ? Colors.white : Colors.grey[600],
                        ),
                      ),
                    ),
                    if (!isSidebarCollapsed) ...[
                      const SizedBox(width: 14),
                      AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 300),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: isActive
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: isActive ? Colors.white : Colors.grey[600],
                          letterSpacing: 0.3,
                        ),
                        child: Text(label),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
