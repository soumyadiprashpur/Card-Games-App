import 'card.dart';
import 'config.dart';
import 'evaluator.dart';

/// Phases of a hand. The engine only ever rests in [preflop], [flop],
/// [turn], [river] (waiting for a player) or [matchEnd]: showdown, paying
/// out and dealing the next hand happen inside one `apply` call, and the
/// finished hand is kept in `lastHandResult`. [showdown] and [handEnd] exist
/// so that code describing a hand's life cycle can name them.
enum PokerPhase { preflop, flop, turn, river, showdown, handEnd, matchEnd }

enum PokerActionKind { smallBlind, bigBlind, fold, check, call, bet, raise }

/// One entry in the current hand's action history (public information).
class PokerActionRecord {
  const PokerActionRecord({
    required this.seat,
    required this.kind,
    required this.street,
    required this.amountTo,
    required this.added,
    required this.allIn,
  });

  final int seat;
  final PokerActionKind kind;

  /// [PokerPhase.preflop], [PokerPhase.flop], [PokerPhase.turn] or
  /// [PokerPhase.river].
  final PokerPhase street;

  /// The seat's total for this street after the action.
  final int amountTo;

  /// Chips the seat put in with this action.
  final int added;

  /// The action put the seat all-in.
  final bool allIn;

  bool get isAggressive =>
      kind == PokerActionKind.bet || kind == PokerActionKind.raise;

  Map<String, Object?> toJson() => {
        'seat': seat,
        'kind': kind.name,
        'street': street.name,
        'amountTo': amountTo,
        'added': added,
        'allIn': allIn,
      };

  factory PokerActionRecord.fromJson(Map<String, Object?> j) =>
      PokerActionRecord(
        seat: j['seat'] as int,
        kind: PokerActionKind.values.byName(j['kind'] as String),
        street: PokerPhase.values.byName(j['street'] as String),
        amountTo: j['amountTo'] as int,
        added: j['added'] as int,
        allIn: j['allIn'] as bool,
      );

  @override
  String toString() =>
      'seat $seat ${kind.name} $amountTo${allIn ? ' (all-in)' : ''}';
}

/// A pot (main pot first, then side pots) and the seats that can win it.
class PokerPot {
  PokerPot({required this.amount, required List<int> eligible})
      : eligible = List.unmodifiable(eligible);

  final int amount;
  final List<int> eligible;

  Map<String, Object?> toJson() => {'amount': amount, 'eligible': eligible};
  factory PokerPot.fromJson(Map<String, Object?> j) => PokerPot(
        amount: j['amount'] as int,
        eligible: (j['eligible'] as List).cast<int>(),
      );
}

/// Splits chips put in by each seat ([contributed]) into a main pot and side
/// pots. Seats that folded still feed the pots but cannot win them.
List<PokerPot> computePots(List<int> contributed, List<bool> folded) {
  final levels = <int>{
    for (var s = 0; s < contributed.length; s++)
      if (!folded[s] && contributed[s] > 0) contributed[s],
  }.toList()
    ..sort();
  final pots = <PokerPot>[];
  var prev = 0;
  for (final level in levels) {
    var amount = 0;
    for (final c in contributed) {
      if (c > prev) amount += (c < level ? c : level) - prev;
    }
    final eligible = [
      for (var s = 0; s < contributed.length; s++)
        if (!folded[s] && contributed[s] >= level) s,
    ];
    if (amount > 0) pots.add(PokerPot(amount: amount, eligible: eligible));
    prev = level;
  }
  // Chips above the highest live contribution (only possible from folded
  // seats in unusual cases) go to the last pot.
  var leftover = 0;
  for (final c in contributed) {
    if (c > prev) leftover += c - prev;
  }
  if (leftover > 0) {
    if (pots.isEmpty) {
      pots.add(PokerPot(amount: leftover, eligible: [
        for (var s = 0; s < contributed.length; s++)
          if (!folded[s]) s,
      ]));
    } else {
      final last = pots.removeLast();
      pots.add(
          PokerPot(amount: last.amount + leftover, eligible: last.eligible));
    }
  }
  return pots;
}

/// How one pot was won.
class PotResult {
  PotResult({
    required this.amount,
    required List<int> eligible,
    required List<int> winners,
    required List<int> shares,
    required this.handDescription,
  })  : eligible = List.unmodifiable(eligible),
        winners = List.unmodifiable(winners),
        shares = List.unmodifiable(shares);

  final int amount;
  final List<int> eligible;

  /// Winning seats, starting with the first one left of the button.
  final List<int> winners;

  /// Chips won by each of [winners] (same order). Odd chips go one each to
  /// the first winners left of the button.
  final List<int> shares;

  /// The winning hand, e.g. "Flush, Ace high". Null when the pot was not
  /// contested at showdown (everyone else folded, or only one seat could
  /// win it).
  final String? handDescription;

  Map<String, Object?> toJson() => {
        'amount': amount,
        'eligible': eligible,
        'winners': winners,
        'shares': shares,
        'handDescription': handDescription,
      };

  factory PotResult.fromJson(Map<String, Object?> j) => PotResult(
        amount: j['amount'] as int,
        eligible: (j['eligible'] as List).cast<int>(),
        winners: (j['winners'] as List).cast<int>(),
        shares: (j['shares'] as List).cast<int>(),
        handDescription: j['handDescription'] as String?,
      );
}

/// Hole cards shown at showdown.
class ShownHand {
  ShownHand(
      {required this.seat, required List<PokerCard> cards, required this.rank})
      : cards = List.unmodifiable(cards);

  final int seat;
  final List<PokerCard> cards;

  /// Best 5-card hand with the board.
  final HandRank rank;

  HandCategory get category => rank.category;
  String get description => rank.describe();

  Map<String, Object?> toJson() => {
        'seat': seat,
        'cards': [for (final c in cards) c.code],
        'rank': rank.value,
        'description': description,
        'category': category.name,
      };

  factory ShownHand.fromJson(Map<String, Object?> j) => ShownHand(
        seat: j['seat'] as int,
        cards: [
          for (final c in j['cards'] as List) PokerCard.parse(c as String)
        ],
        rank: HandRank(j['rank'] as int),
      );
}

/// The result of the most recent finished hand.
class PokerHandResult {
  PokerHandResult({
    required this.handNumber,
    required List<PokerCard> board,
    required this.endedByFold,
    required List<PotResult> pots,
    required List<ShownHand> shown,
    required List<int> contributed,
    required List<int> payouts,
    required List<int> stacksAfter,
    required List<int> bustedSeats,
  })  : board = List.unmodifiable(board),
        pots = List.unmodifiable(pots),
        shown = List.unmodifiable(shown),
        contributed = List.unmodifiable(contributed),
        payouts = List.unmodifiable(payouts),
        stacksAfter = List.unmodifiable(stacksAfter),
        bustedSeats = List.unmodifiable(bustedSeats);

  final int handNumber;

  /// The final board (fewer than 5 cards if the hand ended by folding).
  final List<PokerCard> board;

  /// True when everyone but one seat folded (no cards are shown).
  final bool endedByFold;

  final List<PotResult> pots;

  /// Hands shown at showdown, in showing order (the last aggressor on the
  /// final betting street first, otherwise the first seat left of the
  /// button). Empty when [endedByFold].
  final List<ShownHand> shown;

  /// Chips each seat put into the pot this hand (after any uncalled bet was
  /// returned).
  final List<int> contributed;

  /// Chips each seat won this hand.
  final List<int> payouts;

  /// Stacks after the payout.
  final List<int> stacksAfter;

  /// Seats that went out in this hand.
  final List<int> bustedSeats;

  /// Net change per seat: `payouts[s] - contributed[s]`.
  List<int> get net => [
        for (var s = 0; s < payouts.length; s++) payouts[s] - contributed[s],
      ];

  /// Total chips in all pots.
  int get totalPot => pots.fold(0, (a, p) => a + p.amount);

  /// Seats that won any chips, in seat order.
  List<int> get winners => [
        for (var s = 0; s < payouts.length; s++)
          if (payouts[s] > 0) s,
      ];

  ShownHand? shownFor(int seat) {
    for (final h in shown) {
      if (h.seat == seat) return h;
    }
    return null;
  }

  Map<String, Object?> toJson() => {
        'handNumber': handNumber,
        'board': [for (final c in board) c.code],
        'endedByFold': endedByFold,
        'pots': [for (final p in pots) p.toJson()],
        'shown': [for (final h in shown) h.toJson()],
        'contributed': contributed,
        'payouts': payouts,
        'stacksAfter': stacksAfter,
        'bustedSeats': bustedSeats,
      };

  factory PokerHandResult.fromJson(Map<String, Object?> j) {
    Map<String, Object?> obj(Object? o) => (o as Map).cast<String, Object?>();
    return PokerHandResult(
      handNumber: j['handNumber'] as int,
      board: [for (final c in j['board'] as List) PokerCard.parse(c as String)],
      endedByFold: j['endedByFold'] as bool,
      pots: [for (final p in j['pots'] as List) PotResult.fromJson(obj(p))],
      shown: [for (final h in j['shown'] as List) ShownHand.fromJson(obj(h))],
      contributed: (j['contributed'] as List).cast<int>(),
      payouts: (j['payouts'] as List).cast<int>(),
      stacksAfter: (j['stacksAfter'] as List).cast<int>(),
      bustedSeats: (j['bustedSeats'] as List).cast<int>(),
    );
  }
}

/// The full, authoritative state of a match. Immutable; the engine produces
/// a new state for every accepted action. Never send this to a client — use
/// `PokerEngine.viewFor` instead (it holds the deck and every hole card).
class PokerState {
  PokerState({
    required this.matchSeed,
    required this.stateVersion,
    required this.config,
    required this.handNumber,
    required this.button,
    required this.smallBlindSeat,
    required this.bigBlindSeat,
    required this.smallBlind,
    required this.bigBlind,
    required List<int> stacks,
    required List<bool> busted,
    required List<int> bustOrder,
    required this.phase,
    required List<PokerCard> deck,
    required List<PokerCard> board,
    required List<List<PokerCard>> holeCards,
    required List<int> committed,
    required List<int> totalCommitted,
    required List<bool> folded,
    required List<bool> allIn,
    required List<int> actedAt,
    required this.fullRaises,
    required this.turn,
    required this.currentBet,
    required this.lastRaiseSize,
    required this.lastAggressor,
    required List<PokerActionRecord> history,
    required this.lastHandResult,
    List<PokerHandResult> recentHandResults = const [],
    required this.winner,
  })  : recentHandResults = List.unmodifiable(recentHandResults),
        stacks = List.unmodifiable(stacks),
        busted = List.unmodifiable(busted),
        bustOrder = List.unmodifiable(bustOrder),
        deck = List.unmodifiable(deck),
        board = List.unmodifiable(board),
        holeCards = List.unmodifiable(
            [for (final h in holeCards) List<PokerCard>.unmodifiable(h)]),
        committed = List.unmodifiable(committed),
        totalCommitted = List.unmodifiable(totalCommitted),
        folded = List.unmodifiable(folded),
        allIn = List.unmodifiable(allIn),
        actedAt = List.unmodifiable(actedAt),
        history = List.unmodifiable(history);

  static const int format = 1;

  // --- match ---

  /// Secret: the decks can be rebuilt from it. Never sent to clients.
  final int matchSeed;

  /// Increases by 1 for every accepted action.
  final int stateVersion;
  final PokerConfig config;

  /// 1-based number of the current hand (the last hand once the match ended).
  final int handNumber;

  // --- table ---
  final int button;
  final int smallBlindSeat;
  final int bigBlindSeat;

  /// Blinds of the current hand.
  final int smallBlind;
  final int bigBlind;

  /// Chips behind (not counting chips already bet this hand).
  final List<int> stacks;

  /// Seats that are out of the match.
  final List<bool> busted;

  /// Seats in the order they went out (first out first).
  final List<int> bustOrder;

  // --- hand ---
  final PokerPhase phase;

  /// Secret: the undealt cards of this hand, in dealing order (burn cards
  /// included).
  final List<PokerCard> deck;

  /// 0, 3, 4 or 5 community cards.
  final List<PokerCard> board;

  /// Secret: each seat's two hole cards (empty for busted seats).
  final List<List<PokerCard>> holeCards;

  /// Chips each seat has put in on the current street.
  final List<int> committed;

  /// Chips each seat has put in this hand (all streets, current included).
  final List<int> totalCommitted;

  /// Folded this hand. Busted seats count as folded.
  final List<bool> folded;
  final List<bool> allIn;

  /// For each seat: the value of [fullRaises] when it last acted this street,
  /// or -1 if it has not acted yet. A seat may raise only if it has not
  /// acted, or a full raise has been made since (so a short all-in raise
  /// does not reopen the betting).
  final List<int> actedAt;

  /// Full bets/raises made on this street.
  final int fullRaises;

  // --- betting ---

  /// Seat that must act; null only once the match has ended.
  final int? turn;

  /// The highest street total so far.
  final int currentBet;

  /// Size of the last full bet or raise this street (at least the big blind).
  final int lastRaiseSize;

  /// Smallest legal "raise to" (a short all-in may be less).
  int get minRaiseTo => currentBet == 0 ? bigBlind : currentBet + lastRaiseSize;

  /// The last seat to bet or raise on this street, if any.
  final int? lastAggressor;

  /// This hand's actions so far (blinds included).
  final List<PokerActionRecord> history;

  // --- results ---

  /// The most recently finished hand (kept until another hand finishes).
  final PokerHandResult? lastHandResult;

  /// The hands finished by the action that produced this state, oldest
  /// first. Usually empty or one hand; more than one when the following
  /// hand needed no decisions (e.g. both players all-in from the blinds).
  /// Show each of these; [lastHandResult] is the last of them.
  final List<PokerHandResult> recentHandResults;

  /// The seat holding all the chips once [phase] is [PokerPhase.matchEnd].
  final int? winner;

  /// The main pot and side pots from chips collected on earlier streets (this
  /// street's bets are still in [committed]).
  List<PokerPot> get pots => computePots(
        [
          for (var s = 0; s < config.seats; s++)
            totalCommitted[s] - committed[s]
        ],
        folded,
      );

  /// All chips in the middle, current-street bets included.
  int get potTotal => totalCommitted.fold(0, (a, b) => a + b);

  /// Seats still in the match.
  List<int> get liveSeats => [
        for (var s = 0; s < config.seats; s++)
          if (!busted[s]) s,
      ];

  PokerStateDraft toDraft() => PokerStateDraft._from(this);

  Map<String, Object?> toJson() => {
        'format': format,
        'matchSeed': matchSeed,
        'stateVersion': stateVersion,
        'config': config.toJson(),
        'handNumber': handNumber,
        'button': button,
        'smallBlindSeat': smallBlindSeat,
        'bigBlindSeat': bigBlindSeat,
        'smallBlind': smallBlind,
        'bigBlind': bigBlind,
        'stacks': stacks,
        'busted': busted,
        'bustOrder': bustOrder,
        'phase': phase.name,
        'deck': [for (final c in deck) c.code],
        'board': [for (final c in board) c.code],
        'holeCards': [
          for (final h in holeCards) [for (final c in h) c.code],
        ],
        'committed': committed,
        'totalCommitted': totalCommitted,
        'folded': folded,
        'allIn': allIn,
        'actedAt': actedAt,
        'fullRaises': fullRaises,
        'turn': turn,
        'currentBet': currentBet,
        'lastRaiseSize': lastRaiseSize,
        'lastAggressor': lastAggressor,
        'pots': [for (final p in pots) p.toJson()],
        'history': [for (final h in history) h.toJson()],
        'lastHandResult': lastHandResult?.toJson(),
        'recentHandResults': [for (final r in recentHandResults) r.toJson()],
        'winner': winner,
      };

  factory PokerState.fromJson(Map<String, Object?> j) {
    final format = j['format'];
    if (format != PokerState.format) {
      throw FormatException('Unsupported poker state format: $format');
    }
    Map<String, Object?> obj(Object? o) => (o as Map).cast<String, Object?>();
    List<PokerCard> cardList(Object? o) =>
        [for (final c in o as List) PokerCard.parse(c as String)];
    return PokerState(
      matchSeed: j['matchSeed'] as int,
      stateVersion: j['stateVersion'] as int,
      config: PokerConfig.fromJson(obj(j['config'])),
      handNumber: j['handNumber'] as int,
      button: j['button'] as int,
      smallBlindSeat: j['smallBlindSeat'] as int,
      bigBlindSeat: j['bigBlindSeat'] as int,
      smallBlind: j['smallBlind'] as int,
      bigBlind: j['bigBlind'] as int,
      stacks: (j['stacks'] as List).cast<int>(),
      busted: (j['busted'] as List).cast<bool>(),
      bustOrder: (j['bustOrder'] as List).cast<int>(),
      phase: PokerPhase.values.byName(j['phase'] as String),
      deck: cardList(j['deck']),
      board: cardList(j['board']),
      holeCards: [for (final h in j['holeCards'] as List) cardList(h)],
      committed: (j['committed'] as List).cast<int>(),
      totalCommitted: (j['totalCommitted'] as List).cast<int>(),
      folded: (j['folded'] as List).cast<bool>(),
      allIn: (j['allIn'] as List).cast<bool>(),
      actedAt: (j['actedAt'] as List).cast<int>(),
      fullRaises: j['fullRaises'] as int,
      turn: j['turn'] as int?,
      currentBet: j['currentBet'] as int,
      lastRaiseSize: j['lastRaiseSize'] as int,
      lastAggressor: j['lastAggressor'] as int?,
      history: [
        for (final h in j['history'] as List)
          PokerActionRecord.fromJson(obj(h)),
      ],
      lastHandResult: j['lastHandResult'] == null
          ? null
          : PokerHandResult.fromJson(obj(j['lastHandResult'])),
      recentHandResults: [
        for (final r in (j['recentHandResults'] as List?) ?? const [])
          PokerHandResult.fromJson(obj(r)),
      ],
      winner: j['winner'] as int?,
    );
  }
}

/// Mutable working copy used inside the engine (and by tests that build
/// positions). Call [build] to get an immutable [PokerState].
class PokerStateDraft {
  PokerStateDraft._from(PokerState s)
      : matchSeed = s.matchSeed,
        stateVersion = s.stateVersion,
        config = s.config,
        handNumber = s.handNumber,
        button = s.button,
        smallBlindSeat = s.smallBlindSeat,
        bigBlindSeat = s.bigBlindSeat,
        smallBlind = s.smallBlind,
        bigBlind = s.bigBlind,
        stacks = List.of(s.stacks),
        busted = List.of(s.busted),
        bustOrder = List.of(s.bustOrder),
        phase = s.phase,
        deck = List.of(s.deck),
        board = List.of(s.board),
        holeCards = [for (final h in s.holeCards) List.of(h)],
        committed = List.of(s.committed),
        totalCommitted = List.of(s.totalCommitted),
        folded = List.of(s.folded),
        allIn = List.of(s.allIn),
        actedAt = List.of(s.actedAt),
        fullRaises = s.fullRaises,
        turn = s.turn,
        currentBet = s.currentBet,
        lastRaiseSize = s.lastRaiseSize,
        lastAggressor = s.lastAggressor,
        history = List.of(s.history),
        lastHandResult = s.lastHandResult,
        recentHandResults = List.of(s.recentHandResults),
        winner = s.winner;

  int matchSeed;
  int stateVersion;
  PokerConfig config;
  int handNumber;
  int button;
  int smallBlindSeat;
  int bigBlindSeat;
  int smallBlind;
  int bigBlind;
  List<int> stacks;
  List<bool> busted;
  List<int> bustOrder;
  PokerPhase phase;
  List<PokerCard> deck;
  List<PokerCard> board;
  List<List<PokerCard>> holeCards;
  List<int> committed;
  List<int> totalCommitted;
  List<bool> folded;
  List<bool> allIn;
  List<int> actedAt;
  int fullRaises;
  int? turn;
  int currentBet;
  int lastRaiseSize;
  int? lastAggressor;
  List<PokerActionRecord> history;
  PokerHandResult? lastHandResult;
  List<PokerHandResult> recentHandResults;
  int? winner;

  PokerState build() => PokerState(
        matchSeed: matchSeed,
        stateVersion: stateVersion,
        config: config,
        handNumber: handNumber,
        button: button,
        smallBlindSeat: smallBlindSeat,
        bigBlindSeat: bigBlindSeat,
        smallBlind: smallBlind,
        bigBlind: bigBlind,
        stacks: stacks,
        busted: busted,
        bustOrder: bustOrder,
        phase: phase,
        deck: deck,
        board: board,
        holeCards: holeCards,
        committed: committed,
        totalCommitted: totalCommitted,
        folded: folded,
        allIn: allIn,
        actedAt: actedAt,
        fullRaises: fullRaises,
        turn: turn,
        currentBet: currentBet,
        lastRaiseSize: lastRaiseSize,
        lastAggressor: lastAggressor,
        history: history,
        lastHandResult: lastHandResult,
        recentHandResults: recentHandResults,
        winner: winner,
      );
}
