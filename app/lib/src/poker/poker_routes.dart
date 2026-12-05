/// Poker locations and the "Play with bots" arguments. Re-exported by
/// `ui/hub/poker_hook.dart`, which is where the shell picks them up.
library;

import 'package:flutter/foundation.dart';

/// The bot level picked in the poker hub. Sent as its [name] (`easy`/`hard`).
enum PokerDifficulty {
  easy('Easy', 'Bots that play loose and make mistakes.'),
  hard('Hard', 'Bots that play solid, thinking poker.');

  const PokerDifficulty(this.label, this.description);
  final String label;
  final String description;

  /// Parses a saved name; anything unknown is [easy].
  static PokerDifficulty fromName(Object? name) => PokerDifficulty.values
      .firstWhere((d) => d.name == name, orElse: () => PokerDifficulty.easy);
}

/// What "Play with bots" asks for: the bot level and the table size (you
/// plus `seats - 1` bots). Offline poker always uses 6 seats (the hub's
/// dialog sends [defaultSeats]); the route still accepts 2..6 so tests and
/// old links keep working.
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
    final difficulty = PokerDifficulty.fromName(q['difficulty']);
    final seats = (int.tryParse(q['seats'] ?? '') ?? defaultSeats).clamp(
      minSeats,
      maxSeats,
    );
    return PokerTableArgs(difficulty: difficulty, seats: seats);
  }

  /// The location that opens a new table with these args.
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

  /// A new table vs bots: `/poker/table/<difficulty>/<seats>`. It asks
  /// before replacing a saved match, starts the match and then replaces
  /// itself with [table].
  static const newTablePath = 'table/:difficulty/:seats';

  /// The saved offline match: `/poker/table`.
  static const tablePath = 'table';
  static const friendsPath = 'friends';
  static const rulesPath = 'rules';
  static const table = '$hub/$tablePath';
  static const friends = '$hub/$friendsPath';
  static const rules = '$hub/$rulesPath';
}
