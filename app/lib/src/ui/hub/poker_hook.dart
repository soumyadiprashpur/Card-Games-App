/// POKER HOOK: the one place where the poker screens plug into the app shell.
///
/// The shell (game picker at `/`, poker hub at `/poker`) builds its poker
/// routes from [pokerRoutes] and its "Continue poker" button from
/// [pokerResumeBanner]. The poker game itself lives in `lib/src/poker/**`
/// (see its README.md).
///
/// ## Routes (all children of `/poker`, so Back returns to the poker hub)
///
/// | Location                            | Route path (under `/poker`) | Opened by               | Screen |
/// |-------------------------------------|-----------------------------|-------------------------|--------|
/// | `/poker/table/<difficulty>/<seats>` | `table/:difficulty/:seats`  | hub "Play with bots"    | `PokerNewTableScreen`: asks "Start a new match?" over a saved match, starts it, then goes to `/poker/table` |
/// | `/poker/table`                      | `table`                     | "Continue poker", the launcher above | `PokerTableScreen` (offline) inside `PokerBotsGate` |
/// | `/poker/friends`                    | `friends`                   | hub "Play with friends" | `FriendsHubScreen(game: poker)`: create a poker room (2–10 players, bots) or join by code |
/// | `/poker/rules`                      | `rules`                     | hub "Rules", table Rules button (pushed) | `PokerRulesScreen` |
///
/// `difficulty` is `easy` or `hard`. Offline poker is always 6 players, so
/// the hub sends `seats` = 6; `PokerTableArgs.fromParams` turns bad values
/// into the defaults (Easy, 6) and clamps seats to 2..6.
///
/// Online poker rooms live outside `/poker` (see `app.dart`):
/// `/proom/<code>` is the poker lobby (`PokerLobbyScreen`) and
/// `/proom/<code>/table` the online table (`OnlinePokerTableScope` around
/// `PokerTableScreen`), both inside a `RoomGuard(game: poker)`. A room
/// opened on the other game's route (a poker code joined from the 29 hub,
/// "Rejoin room" at launch) is moved to the right one by the guard.
///
/// The 29 bots pause whenever the location isn't `/table`. The poker bots
/// run only while the location is exactly `/poker/table` and the app is in
/// the foreground (`PokerBotsGate`).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../online/protocol.dart' show OnlineGame;
import '../../poker/poker_routes.dart';
import '../../poker/ui/poker_rules_screen.dart';
import '../../poker/ui/poker_table_screen.dart';
import '../friends/friends_hub.dart';
import '../theme.dart';
import 'hub_back_button.dart';

export '../../poker/poker_routes.dart';

/// The child routes of `/poker`.
List<RouteBase> pokerRoutes() => [
  GoRoute(
    path: PokerRoutes.newTablePath,
    builder: (_, state) => PokerNewTableScreen(
      args: PokerTableArgs.fromParams(state.pathParameters),
    ),
  ),
  GoRoute(
    path: PokerRoutes.tablePath,
    builder: (_, _) => const PokerBotsGate(child: PokerTableScreen()),
  ),
  GoRoute(
    path: PokerRoutes.friendsPath,
    builder: (_, state) => FriendsHubScreen(
      game: OnlineGame.poker,
      initialCode: state.uri.queryParameters['code'],
    ),
  ),
  GoRoute(
    path: PokerRoutes.rulesPath,
    builder: (_, _) => const PokerRulesScreen(),
  ),
];

/// "Continue poker" for a saved match, or null when there is nothing to
/// resume. Shown on the game picker and at the top of the poker hub.
Widget? pokerResumeBanner(BuildContext context, WidgetRef ref) =>
    pokerContinueButton(context, ref);

/// PLACEHOLDER screen for a poker route that isn't built yet (friends).
class PokerComingSoonScreen extends StatelessWidget {
  const PokerComingSoonScreen({
    super.key,
    required this.title,
    required this.detail,
  });

  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: HubBackStack(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(56, 16, 56, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.casino, color: Royal.gold, size: 48),
              const SizedBox(height: 12),
              Text(title, textAlign: TextAlign.center, style: Royal.title(28)),
              const SizedBox(height: 8),
              Text(
                'Poker table coming soon',
                key: const ValueKey('poker-coming-soon'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium
                    ?.copyWith(color: Royal.cream),
              ),
              const SizedBox(height: 4),
              Text(
                detail,
                key: const ValueKey('poker-coming-soon-detail'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: Royal.textSoft),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
