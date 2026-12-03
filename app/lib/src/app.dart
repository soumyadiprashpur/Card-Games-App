import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'game/game_controller.dart';
import 'ui/home_screen.dart';
import 'ui/info_screens.dart';
import 'ui/table_screen.dart';
import 'ui/theme.dart';

GoRouter buildRouter({required bool resumeMatch}) => GoRouter(
  // A match to go back to (in progress, or its final result unseen) opens
  // straight onto the table.
  initialLocation: resumeMatch ? '/table' : '/',
  routes: [
    GoRoute(path: '/', builder: (_, _) => const HomeScreen()),
    GoRoute(path: '/table', builder: (_, _) => const TableScreen()),
    GoRoute(path: '/rules', builder: (_, _) => const RulesScreen()),
    GoRoute(path: '/stats', builder: (_, _) => const StatsScreen()),
    GoRoute(path: '/settings', builder: (_, _) => const SettingsScreen()),
  ],
);

class TwentyNineApp extends ConsumerStatefulWidget {
  const TwentyNineApp({super.key});

  @override
  ConsumerState<TwentyNineApp> createState() => _TwentyNineAppState();
}

class _TwentyNineAppState extends ConsumerState<TwentyNineApp> {
  late final GoRouter _router = buildRouter(
    resumeMatch: ref.read(gameProvider).resumable,
  );
  late final AppLifecycleListener _lifecycle;
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    // Bots play only while the table is on screen and the app is visible.
    _lifecycle = AppLifecycleListener(
      onStateChange: (s) {
        _foreground =
            s == AppLifecycleState.resumed || s == AppLifecycleState.inactive;
        _syncBots();
      },
    );
    _router.routerDelegate.addListener(_syncBots);
    _syncBots();
  }

  void _syncBots() {
    final onTable =
        _router.routerDelegate.currentConfiguration.uri.path == '/table';
    ref.read(gameProvider.notifier).setPaused(!(_foreground && onTable));
  }

  @override
  void dispose() {
    _router.routerDelegate.removeListener(_syncBots);
    _lifecycle.dispose();
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    title: '29 Card Game',
    debugShowCheckedModeBanner: false,
    // One royal maroon & gold look in both light and dark system modes.
    theme: Royal.theme(),
    darkTheme: Royal.theme(),
    routerConfig: _router,
  );
}
