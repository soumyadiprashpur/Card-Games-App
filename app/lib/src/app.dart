import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'game/game_controller.dart';
import 'online/protocol.dart' show OnlineGame;
import 'poker/ui/poker_table_screen.dart';
import 'table/online_table_source.dart';
import 'ui/friends/friends_hub.dart';
import 'ui/friends/friends_providers.dart';
import 'ui/friends/lobby_screen.dart';
import 'ui/friends/room_guard.dart';
import 'ui/home_screen.dart';
import 'ui/hub/poker_hook.dart';
import 'ui/hub/poker_hub.dart';
import 'ui/hub/twenty_nine_hub.dart';
import 'ui/info_screens.dart';
import 'ui/poker_online/online_poker_table_scope.dart';
import 'ui/poker_online/poker_lobby_screen.dart';
import 'ui/table_screen.dart';
import 'ui/theme.dart';

/// [resumeMatch]: an offline match to go back to. [activeRoom]: an online
/// room this player is still in (saved at launch).
GoRouter buildRouter({required bool resumeMatch, bool activeRoom = false}) =>
    GoRouter(
      // A match to go back to (in progress, or its final result unseen) opens
      // straight onto the table, unless an online room is still active: its
      // timers keep running (a bot takes the seat), so Home (the game picker)
      // comes first, with "Rejoin room" as its first button. Starting the app
      // never needs the network.
      initialLocation: resumeMatch && !activeRoom ? '/table' : '/',
      routes: [
        // Home is the game picker. The game hubs are its children, so Back
        // from a hub returns to the picker.
        GoRoute(
          path: '/',
          builder: (_, _) => const HomeScreen(),
          routes: [
            GoRoute(path: '29', builder: (_, _) => const TwentyNineHubScreen()),
            // `/poker` and its children (table, friends, rules): see
            // ui/hub/poker_hook.dart for how the poker screens plug in.
            GoRoute(
              path: 'poker',
              builder: (_, _) => const PokerHubScreen(),
              routes: pokerRoutes(),
            ),
          ],
        ),
        GoRoute(path: '/table', builder: (_, _) => const TableScreen()),
        GoRoute(path: '/friends', builder: (_, _) => const FriendsHubScreen()),
        GoRoute(
          path: '/friends/join',
          builder: (_, state) =>
              FriendsHubScreen(initialCode: state.uri.queryParameters['code']),
        ),
        GoRoute(
          path: '/room/:code',
          builder: (_, state) {
            final code = state.pathParameters['code']!;
            return RoomGuard(
              code: code,
              onTable: false,
              child: LobbyScreen(code: code),
            );
          },
        ),
        GoRoute(
          path: '/room/:code/table',
          builder: (_, state) => RoomGuard(
            code: state.pathParameters['code']!,
            onTable: true,
            child: const OnlineTableScope(child: TableScreen()),
          ),
        ),
        // Online poker rooms: the same guard, poker lobby and table. The
        // guard moves a room to the routes of its game (`room.game`).
        GoRoute(
          path: '/proom/:code',
          builder: (_, state) {
            final code = state.pathParameters['code']!;
            return RoomGuard(
              code: code,
              onTable: false,
              game: OnlineGame.poker,
              child: PokerLobbyScreen(code: code),
            );
          },
        ),
        GoRoute(
          path: '/proom/:code/table',
          builder: (_, state) => RoomGuard(
            code: state.pathParameters['code']!,
            onTable: true,
            game: OnlineGame.poker,
            child: const OnlinePokerTableScope(child: PokerTableScreen()),
          ),
        ),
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
    activeRoom: ref.read(rejoinCodeProvider) != null,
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
    title: 'Card Games',
    debugShowCheckedModeBanner: false,
    // One royal maroon & gold look in both light and dark system modes.
    theme: Royal.theme(),
    darkTheme: Royal.theme(),
    routerConfig: _router,
  );
}
