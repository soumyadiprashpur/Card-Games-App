import 'package:engine_29/engine_29.dart';

/// Bot strength for an offline match (plan v3 §C).
///
/// Saves written before v3 may contain `"medium"`; it loads as [hard].
enum Difficulty {
  easy,
  hard;

  /// Parses a saved name; the retired `"medium"` level loads as [hard].
  static Difficulty fromName(String name) =>
      name == 'medium' ? Difficulty.hard : Difficulty.values.byName(name);
}

extension DifficultyBots on Difficulty {
  /// The bot that plays [seat] when the human sits at [humanSeat].
  ///
  /// Hard: every bot is a [HardBot]. Easy: the partner is a [HardBot] and the
  /// two opponents are [MediumBot]s.
  Bot botFor(int seat, int humanSeat) => switch (this) {
    Difficulty.hard => const HardBot(),
    Difficulty.easy =>
      seat == Seats.partner(humanSeat) ? const HardBot() : const MediumBot(),
  };

  String get label => switch (this) {
    Difficulty.easy => 'Easy',
    Difficulty.hard => 'Hard',
  };

  String get description => switch (this) {
    Difficulty.easy => 'Strong partner, weaker opponents',
    Difficulty.hard => 'Everyone plays their best',
  };
}

/// Everything saved for an offline match. Written as one unit after every
/// accepted move, so a move and its resulting snapshot can't be separated.
class SavedMatch {
  SavedMatch({
    required this.state,
    required List<GameAction> log,
    required this.acknowledgedHand,
    required this.difficulty,
    required this.humanSeat,
    required this.statsRecorded,
    this.matchId,
    this.statsKey,
  }) : log = List.unmodifiable(log);

  final MatchState state;
  final List<GameAction> log;

  /// Highest hand number whose result the player has dismissed.
  final int acknowledgedHand;
  final Difficulty difficulty;
  final int humanSeat;

  /// Legacy marker, set once the match has ended. It is write-only: no app
  /// logic reads it (durable stats recovery uses [statsKey]). It is kept
  /// because format-2 saves require the `statsRecorded` key, so older app
  /// versions can still load saves written by this one.
  final bool statsRecorded;

  /// Unique id given when the match was started (`null` in older saves).
  final int? matchId;

  /// Key of the latest stats event of this match (a contract by the human's
  /// team or the match end), written together with the move that caused it.
  /// If the app was killed before the stats file was written, the event is
  /// finished on next launch (`LocalStats.lastRecordedKey` differs).
  final String? statsKey;

  /// The Hand Result screen must be shown (and bots paused) until dismissed.
  bool get awaitingHandAck {
    final r = state.lastHandResult;
    return r != null && r.handNumber > acknowledgedHand;
  }

  SavedMatch copyWith({
    MatchState? state,
    List<GameAction>? log,
    int? acknowledgedHand,
    bool? statsRecorded,
    String? statsKey,
  }) => SavedMatch(
    state: state ?? this.state,
    log: log ?? this.log,
    acknowledgedHand: acknowledgedHand ?? this.acknowledgedHand,
    difficulty: difficulty,
    humanSeat: humanSeat,
    statsRecorded: statsRecorded ?? this.statsRecorded,
    matchId: matchId,
    statsKey: statsKey ?? this.statsKey,
  );

  Map<String, Object?> toJson() => {
    'format': 2,
    'state': state.toJson(),
    'log': [for (final a in log) a.toJson()],
    'acknowledgedHand': acknowledgedHand,
    'difficulty': difficulty.name,
    'humanSeat': humanSeat,
    'statsRecorded': statsRecorded,
    if (matchId != null) 'matchId': matchId,
    if (statsKey != null) 'statsKey': statsKey,
  };

  /// Throws on a malformed save; `FileLocalStore` sets such a file aside.
  factory SavedMatch.fromJson(Map<String, Object?> j) {
    if (j['format'] != 2) {
      throw FormatException('Unsupported save format: ${j['format']}');
    }
    Map<String, Object?> obj(Object? v) => (v as Map).cast<String, Object?>();
    return SavedMatch(
      state: MatchState.fromJson(obj(j['state'])),
      log: [for (final a in j['log'] as List) GameAction.fromJson(obj(a))],
      acknowledgedHand: j['acknowledgedHand'] as int,
      difficulty: Difficulty.fromName(j['difficulty'] as String),
      humanSeat: j['humanSeat'] as int,
      statsRecorded: j['statsRecorded'] as bool,
      matchId: j['matchId'] as int?,
      statsKey: j['statsKey'] as String?,
    );
  }
}
