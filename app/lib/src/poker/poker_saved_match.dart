import 'package:poker_engine/poker_engine.dart';

import 'poker_routes.dart';

/// Names the bots can get (all short enough for a compact seat plate).
const pokerBotNames = [
  'Arjun',
  'Meera',
  'Kabir',
  'Priyanka',
  'Vikram',
  'Ananya',
  'Rohan',
  'Ishita',
  'Farhan',
  'Devika',
];

/// The display name of the human seat.
const pokerYou = 'You';

extension PokerDifficultyBots on PokerDifficulty {
  /// The bot that plays every bot seat at this level.
  PokerBot get bot => switch (this) {
    PokerDifficulty.easy => const EasyPokerBot(),
    PokerDifficulty.hard => const HardPokerBot(),
  };
}

/// Picks `seats - 1` different bot names for a match (seeded, so a match
/// always gets the same names) and puts "You" at [humanSeat].
List<String> pokerSeatNames(int seats, int humanSeat, int seed) {
  final pool = List.of(pokerBotNames);
  final rng = PokerRng.derive([seed, 0x4A3E]);
  for (var i = pool.length - 1; i > 0; i--) {
    final j = rng.nextInt(i + 1);
    final t = pool[i];
    pool[i] = pool[j];
    pool[j] = t;
  }
  var k = 0;
  return [
    for (var s = 0; s < seats; s++) s == humanSeat ? pokerYou : pool[k++],
  ];
}

/// Everything saved for an offline poker match. Written as one unit after
/// every accepted action, before the result is shown.
class PokerSavedMatch {
  PokerSavedMatch({
    required this.state,
    required this.difficulty,
    required this.humanSeat,
    required List<String> names,
    required this.matchId,
    this.acknowledgedHand = 0,
    this.watching = false,
    List<PokerCard> lastHoleCards = const [],
    this.lastHoleHand = 0,
  }) : names = List.unmodifiable(names),
       lastHoleCards = List.unmodifiable(lastHoleCards);

  static const int format = 1;

  final PokerState state;
  final PokerDifficulty difficulty;
  final int humanSeat;

  /// Display names by seat ("You" at [humanSeat]).
  final List<String> names;

  /// Unique id given when the match was started.
  final int matchId;

  /// Highest hand number whose result the player has dismissed.
  final int acknowledgedHand;

  /// The player is out and chose "Watch bots finish".
  final bool watching;

  /// The human's hole cards in hand [lastHoleHand], kept so the hand result
  /// can still show them after the engine has dealt the next hand.
  final List<PokerCard> lastHoleCards;
  final int lastHoleHand;

  /// Finished hands not yet dismissed, oldest first. Bots wait while any
  /// are pending.
  List<PokerHandResult> get pendingResults => [
    for (final r in state.recentHandResults)
      if (r.handNumber > acknowledgedHand) r,
  ];

  bool get awaitingResult => pendingResults.isNotEmpty;

  bool get matchOver => state.phase == PokerPhase.matchEnd;

  bool get humanBusted => state.busted[humanSeat];

  /// Something to go back to on the table: a match in progress, or results
  /// (the final hand's included) not yet seen.
  bool get resumable => !matchOver || awaitingResult;

  PokerSavedMatch copyWith({
    PokerState? state,
    int? acknowledgedHand,
    bool? watching,
    List<PokerCard>? lastHoleCards,
    int? lastHoleHand,
  }) => PokerSavedMatch(
    state: state ?? this.state,
    difficulty: difficulty,
    humanSeat: humanSeat,
    names: names,
    matchId: matchId,
    acknowledgedHand: acknowledgedHand ?? this.acknowledgedHand,
    watching: watching ?? this.watching,
    lastHoleCards: lastHoleCards ?? this.lastHoleCards,
    lastHoleHand: lastHoleHand ?? this.lastHoleHand,
  );

  Map<String, Object?> toJson() => {
    'format': format,
    'state': state.toJson(),
    'difficulty': difficulty.name,
    'humanSeat': humanSeat,
    'names': names,
    'matchId': matchId,
    'acknowledgedHand': acknowledgedHand,
    'watching': watching,
    'lastHoleCards': [for (final c in lastHoleCards) c.code],
    'lastHoleHand': lastHoleHand,
  };

  /// Throws [FormatException] (or a type error) for a damaged record.
  factory PokerSavedMatch.fromJson(Map<String, Object?> j) {
    if (j['format'] != format) {
      throw FormatException('Unsupported poker save format: ${j['format']}');
    }
    final state = PokerState.fromJson(
      (j['state'] as Map).cast<String, Object?>(),
    );
    final names = (j['names'] as List).cast<String>();
    final humanSeat = j['humanSeat'] as int;
    if (names.length != state.config.seats ||
        humanSeat < 0 ||
        humanSeat >= state.config.seats) {
      throw const FormatException('Poker save does not match its table');
    }
    return PokerSavedMatch(
      state: state,
      difficulty: PokerDifficulty.fromName(j['difficulty']),
      humanSeat: humanSeat,
      names: names,
      matchId: j['matchId'] as int,
      acknowledgedHand: j['acknowledgedHand'] as int? ?? 0,
      watching: j['watching'] as bool? ?? false,
      lastHoleCards: [
        for (final c in (j['lastHoleCards'] as List?) ?? const [])
          PokerCard.parse(c as String),
      ],
      lastHoleHand: j['lastHoleHand'] as int? ?? 0,
    );
  }
}
