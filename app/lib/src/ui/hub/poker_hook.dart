/// POKER HOOK: the one place where the poker screens plug into the app shell.
///
/// The shell (game picker at `/`, poker hub at `/poker`) is done. The poker
/// game (`app/lib/src/poker/**`) replaces the placeholders in this file and
/// nothing else in the shell needs to change.
///
/// ## Routes (all children of `/poker`, so Back returns to the poker hub)
///
/// | Location                          | Route path (under `/poker`)   | Opened by               | Params |
/// |-----------------------------------|-------------------------------|-------------------------|--------|
/// | `/poker/table/<difficulty>/<seats>` | `table/:difficulty/:seats`  | hub "Play with bots"    | `difficulty`: `easy` or `hard`; `seats`: 2..6 (dialog default 6), you plus `seats - 1` bots |
/// | `/poker/friends`                  | `friends`                     | hub "Play with friends" | none   |
/// | `/poker/rules`                    | `rules`                       | hub "Rules"             | none   |
///
/// e.g. Hard bots at a 3-handed table: `/poker/table/hard/3`. Build it with
/// `PokerTableArgs(difficulty: PokerDifficulty.hard, seats: 3).location`
/// and read it back with `PokerTableArgs.fromParams(state.pathParameters)`,
/// which turns bad values into the defaults (Easy, 6) and clamps seats to
/// 2..6. (Path params, not a query: go_router keeps a child's query on the
/// parent locations after Back.)
///
/// ## How to wire the real screens
///
/// 1. In [pokerRoutes], swap each placeholder builder for the real screen,
///    keeping the paths:
///    ```dart
///    GoRoute(
///      path: PokerRoutes.newTablePath, // 'table/:difficulty/:seats'
///      builder: (_, state) => PokerTableScreen(
///        args: PokerTableArgs.fromParams(state.pathParameters),
///      ),
///    ),
///    ```
///    This route receives every "Play with bots" pick, so it decides
///    whether to start a new match (`args.difficulty`, `args.seats`) or to
///    warn about a saved match first (as the 29 hub does with "Start a new
///    match?"). For "Continue" on a saved match, add a sibling route here,
///    e.g. `GoRoute(path: 'table', ...)` = `/poker/table` (free: nothing
///    uses it yet).
/// 2. For a saved poker match, return a button from [pokerResumeBanner]
///    (e.g. "Continue poker match" going to the table). It shows on the game
///    picker under the 29 resume/rejoin buttons, and at the top of the poker
///    hub. Return null when there is nothing to resume.
/// 3. Leaving the poker table: `context.go(PokerRoutes.hub)`.
///
/// The bots of 29 pause whenever the location isn't `/table`; poker bots
/// need their own pause rule (e.g. run only while the location starts with
/// [PokerRoutes.table]).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'hub_back_button.dart';

/// The bot level picked in the poker hub. Sent as its [name] (`easy`/`hard`).
enum PokerDifficulty {
  easy('Easy', 'Bots that play loose and make mistakes.'),
  hard('Hard', 'Bots that play solid, thinking poker.');

  const PokerDifficulty(this.label, this.description);
  final String label;
  final String description;
}

/// What "Play with bots" asks for: the bot level and the table size (you
/// plus `seats - 1` bots).
@immutable
class PokerTableArgs {
  const PokerTableArgs({
    this.difficulty = PokerDifficulty.easy,
    this.seats = defaultSeats,
  }) : assert(seats >= minSeats && seats <= maxSeats);

  static const minSeats = 2;
  static const maxSeats = 6;
  static const defaultSeats = 6;

  final PokerDifficulty difficulty;
  final int seats;

  /// Reads the `difficulty` and `seats` path params of
  /// `/poker/table/:difficulty/:seats` (pass `state.pathParameters`).
  /// Missing or bad values fall back to Easy and 6 seats; seats are clamped
  /// to 2..6.
  factory PokerTableArgs.fromParams(Map<String, String> q) {
    final difficulty = PokerDifficulty.values.firstWhere(
      (d) => d.name == q['difficulty'],
      orElse: () => PokerDifficulty.easy,
    );
    final seats = (int.tryParse(q['seats'] ?? '') ?? defaultSeats).clamp(
      minSeats,
      maxSeats,
    );
    return PokerTableArgs(difficulty: difficulty, seats: seats);
  }

  /// The location that opens the table with these args.
  String get location => '${PokerRoutes.table}/${difficulty.name}/$seats';

  @override
  bool operator ==(Object other) =>
      other is PokerTableArgs &&
      other.difficulty == difficulty &&
      other.seats == seats;

  @override
  int get hashCode => Object.hash(difficulty, seats);

  @override
  String toString() => 'PokerTableArgs(${difficulty.name}, $seats seats)';
}

/// Poker locations. The `*Path` values are the child route paths under
/// [hub].
abstract final class PokerRoutes {
  static const hub = '/poker';

  /// A new table vs bots: `/poker/table/<difficulty>/<seats>`.
  static const newTablePath = 'table/:difficulty/:seats';
  static const tablePath = 'table';
  static const friendsPath = 'friends';
  static const rulesPath = 'rules';
  static const table = '$hub/$tablePath';
  static const friends = '$hub/$friendsPath';
  static const rules = '$hub/$rulesPath';
}

/// The child routes of `/poker`. PLACEHOLDERS: the poker agent replaces the
/// builders (keep the paths). See the file comment.
List<RouteBase> pokerRoutes() => [
  GoRoute(
    path: PokerRoutes.newTablePath,
    builder: (_, state) => PokerComingSoonScreen(
      title: 'Poker table',
      detail: _tableDetail(PokerTableArgs.fromParams(state.pathParameters)),
    ),
  ),
  GoRoute(
    path: PokerRoutes.friendsPath,
    builder: (_, _) => const PokerComingSoonScreen(
      title: 'Poker with friends',
      detail: 'Online poker rooms are on the way.',
    ),
  ),
  GoRoute(
    path: PokerRoutes.rulesPath,
    builder: (_, _) => const PokerComingSoonScreen(
      title: 'Poker rules',
      detail: "No-Limit Texas Hold'em, sit-and-go, 1,000 chips each.",
    ),
  ),
];

String _tableDetail(PokerTableArgs a) =>
    '${a.difficulty.label} bots · ${a.seats} players';

/// A button to resume a saved poker match, or null. PLACEHOLDER: returns
/// null until the poker game saves matches. Shown on the game picker and at
/// the top of the poker hub.
Widget? pokerResumeBanner(BuildContext context, WidgetRef ref) => null;

/// PLACEHOLDER screen for a poker route that isn't built yet.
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
