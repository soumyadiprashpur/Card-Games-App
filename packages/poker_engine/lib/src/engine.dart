import 'card.dart';
import 'config.dart';
import 'evaluator.dart';
import 'moves.dart';
import 'rng.dart';
import 'state.dart';
import 'view.dart';

enum PokerRejectCode { matchOver, wrongVersion, notYourTurn, illegalMove }

sealed class PokerApplyResult {
  const PokerApplyResult();
}

class PokerAccepted extends PokerApplyResult {
  const PokerAccepted(this.state);
  final PokerState state;
}

class PokerRejected extends PokerApplyResult {
  const PokerRejected(this.code, this.reason);
  final PokerRejectCode code;
  final String reason;
  @override
  String toString() => 'PokerRejected(${code.name}: $reason)';
}

/// Whether the seat's aggressive option is a bet (no bet yet on this street)
/// or a raise.
enum RaiseKind { bet, raise }

/// The legal range of "bet to" / "raise to" amounts (street totals,
/// inclusive). [min] may equal [max] (an all-in for less than a full raise).
class RaiseRange {
  const RaiseRange({required this.kind, required this.min, required this.max});

  final RaiseKind kind;
  final int min;
  final int max;

  bool contains(int amountTo) => amountTo >= min && amountTo <= max;

  /// The move for [amountTo] (clamped into the range).
  PokerMove moveTo(int amountTo) {
    final a = amountTo.clamp(min, max);
    return kind == RaiseKind.bet ? BetMove(a) : RaiseMove(a);
  }

  Map<String, Object?> toJson() => {'kind': kind.name, 'min': min, 'max': max};
  factory RaiseRange.fromJson(Map<String, Object?> j) => RaiseRange(
        kind: RaiseKind.values.byName(j['kind'] as String),
        min: j['min'] as int,
        max: j['max'] as int,
      );
}

enum RaisePresetKind {
  halfPot('½ Pot'),
  threeQuarterPot('¾ Pot'),
  pot('Pot'),
  allIn('All-in');

  const RaisePresetKind(this.label);
  final String label;
}

/// A suggested bet/raise size, already clamped to the legal range.
class RaisePreset {
  const RaisePreset(
      {required this.kind, required this.amountTo, required this.move});

  final RaisePresetKind kind;
  final int amountTo;
  final PokerMove move;
  String get label => kind.label;

  Map<String, Object?> toJson() =>
      {'kind': kind.name, 'amountTo': amountTo, 'move': move.toJson()};
  factory RaisePreset.fromJson(Map<String, Object?> j) => RaisePreset(
        kind: RaisePresetKind.values.byName(j['kind'] as String),
        amountTo: j['amountTo'] as int,
        move: PokerMove.fromJson((j['move'] as Map).cast<String, Object?>()),
      );
}

/// Everything [seat] may do now. Empty ([isEmpty]) when it is not the seat's
/// turn.
class PokerLegalActions {
  const PokerLegalActions({
    required this.seat,
    required this.canFold,
    required this.canCheck,
    required this.callAmount,
    required this.raise,
    required this.presets,
    required this.canAllIn,
    required this.allInTo,
  });

  static const none = PokerLegalActions(
    seat: -1,
    canFold: false,
    canCheck: false,
    callAmount: 0,
    raise: null,
    presets: [],
    canAllIn: false,
    allInTo: 0,
  );

  final int seat;
  final bool canFold;
  final bool canCheck;

  /// Chips needed to call (capped at the stack); 0 when there is nothing to
  /// call (then [CallMove] is not legal).
  final int callAmount;
  bool get canCall => callAmount > 0;

  /// Bet/raise range, or null when the seat may not bet or raise (not enough
  /// chips, the betting was not reopened, or everyone else is all-in).
  final RaiseRange? raise;

  /// ½ pot, ¾ pot, pot and all-in sizes; empty when [raise] is null.
  final List<RaisePreset> presets;

  final bool canAllIn;

  /// The seat's street total if it goes all-in.
  final int allInTo;

  bool get isEmpty =>
      !canFold && !canCheck && !canCall && raise == null && !canAllIn;

  /// A representative list of legal moves: fold/check/call, the minimum
  /// bet/raise, each distinct preset, and all-in. Every move in it is legal;
  /// other amounts inside [raise] are legal too.
  List<PokerMove> get moves {
    final out = <PokerMove>[
      if (canFold) const FoldMove(),
      if (canCheck) const CheckMove(),
      if (canCall) const CallMove(),
    ];
    final r = raise;
    if (r != null) {
      final seen = <int>{};
      for (final a in [r.min, for (final p in presets) p.amountTo]) {
        if (seen.add(a)) out.add(r.moveTo(a));
      }
    }
    if (canAllIn) out.add(const AllInMove());
    return out;
  }

  /// Whether [move] is legal.
  bool allows(PokerMove move) => switch (move) {
        FoldMove() => canFold,
        CheckMove() => canCheck,
        CallMove() => canCall,
        BetMove(:final amountTo) => raise != null &&
            raise!.kind == RaiseKind.bet &&
            raise!.contains(amountTo),
        RaiseMove(:final amountTo) => raise != null &&
            raise!.kind == RaiseKind.raise &&
            raise!.contains(amountTo),
        AllInMove() => canAllIn,
      };

  Map<String, Object?> toJson() => {
        'seat': seat,
        'canFold': canFold,
        'canCheck': canCheck,
        'callAmount': callAmount,
        'raise': raise?.toJson(),
        'presets': [for (final p in presets) p.toJson()],
        'canAllIn': canAllIn,
        'allInTo': allInTo,
      };

  factory PokerLegalActions.fromJson(Map<String, Object?> j) =>
      PokerLegalActions(
        seat: j['seat'] as int,
        canFold: j['canFold'] as bool,
        canCheck: j['canCheck'] as bool,
        callAmount: j['callAmount'] as int,
        raise: j['raise'] == null
            ? null
            : RaiseRange.fromJson((j['raise'] as Map).cast<String, Object?>()),
        presets: [
          for (final p in j['presets'] as List)
            RaisePreset.fromJson((p as Map).cast<String, Object?>()),
        ],
        canAllIn: j['canAllIn'] as bool,
        allInTo: j['allInTo'] as int,
      );

  @override
  String toString() => 'PokerLegalActions(seat $seat: $moves'
      '${raise == null ? '' : ', range ${raise!.min}..${raise!.max}'})';
}

abstract final class PokerEngine {
  /// Starts a new match. Hand 1 is dealt and the blinds are posted at once.
  static PokerState newMatch(
      {required int matchSeed, required PokerConfig config}) {
    config.validate();
    final n = config.seats;
    final firstButton = PokerRng.derive([matchSeed, 0xB77]).nextInt(n);
    final empty = PokerState(
      matchSeed: matchSeed,
      stateVersion: 0,
      config: config,
      handNumber: 0,
      button: (firstButton + n - 1) % n, // _startHand moves it on one seat.
      smallBlindSeat: 0,
      bigBlindSeat: 0,
      smallBlind: 0,
      bigBlind: 0,
      stacks: List.filled(n, config.startingStack),
      busted: List.filled(n, false),
      bustOrder: const [],
      phase: PokerPhase.preflop,
      deck: const [],
      board: const [],
      holeCards: List.generate(n, (_) => const <PokerCard>[]),
      committed: List.filled(n, 0),
      totalCommitted: List.filled(n, 0),
      folded: List.filled(n, false),
      allIn: List.filled(n, false),
      actedAt: List.filled(n, -1),
      fullRaises: 0,
      turn: null,
      currentBet: 0,
      lastRaiseSize: 0,
      lastAggressor: null,
      history: const [],
      lastHandResult: null,
      winner: null,
    );
    final d = empty.toDraft();
    _startHand(d);
    return d.build();
  }

  /// What [seat] may do now (see [PokerLegalActions]).
  static PokerLegalActions legalActions(PokerState s, int seat) {
    if (s.phase == PokerPhase.matchEnd || s.turn != seat) {
      return PokerLegalActions.none;
    }
    final stack = s.stacks[seat];
    final committed = s.committed[seat];
    final toCall = s.currentBet - committed;
    final othersCanAct = _countActive(s.folded, s.allIn, except: seat) > 0;
    final reopened = s.actedAt[seat] < 0 || s.actedAt[seat] < s.fullRaises;
    final canRaise = stack > toCall && othersCanAct && reopened;
    final allInTo = committed + stack;

    RaiseRange? range;
    var presets = const <RaisePreset>[];
    if (canRaise) {
      final kind = s.currentBet == 0 ? RaiseKind.bet : RaiseKind.raise;
      final minTo = s.minRaiseTo < allInTo ? s.minRaiseTo : allInTo;
      range = RaiseRange(kind: kind, min: minTo, max: allInTo);
      final pot = s.potTotal;
      int sized(double f) {
        if (kind == RaiseKind.bet) return (pot * f).round();
        return s.currentBet + ((pot + toCall) * f).round();
      }

      presets = [
        for (final (k, f) in [
          (RaisePresetKind.halfPot, 0.5),
          (RaisePresetKind.threeQuarterPot, 0.75),
          (RaisePresetKind.pot, 1.0),
        ])
          () {
            final a = sized(f).clamp(range!.min, range.max);
            return RaisePreset(kind: k, amountTo: a, move: range.moveTo(a));
          }(),
        RaisePreset(
            kind: RaisePresetKind.allIn,
            amountTo: allInTo,
            move: range.moveTo(allInTo)),
      ];
    }
    return PokerLegalActions(
      seat: seat,
      canFold: toCall > 0,
      canCheck: toCall <= 0,
      callAmount: toCall > 0 ? (toCall < stack ? toCall : stack) : 0,
      raise: range,
      presets: presets,
      canAllIn: stack > 0 && (stack <= toCall || canRaise),
      allInTo: allInTo,
    );
  }

  /// Applies [action] if it is valid; otherwise explains why not.
  static PokerApplyResult apply(PokerState s, PokerAction action) {
    if (s.phase == PokerPhase.matchEnd) {
      return const PokerRejected(
          PokerRejectCode.matchOver, 'The match has ended.');
    }
    if (action.seat < 0 || action.seat >= s.config.seats) {
      return PokerRejected(
          PokerRejectCode.notYourTurn, 'Invalid seat ${action.seat}.');
    }
    final ev = action.expectedVersion;
    if (ev != null && ev != s.stateVersion) {
      return PokerRejected(PokerRejectCode.wrongVersion,
          'Expected version $ev, state is at ${s.stateVersion}.');
    }
    if (action.seat != s.turn) {
      return PokerRejected(PokerRejectCode.notYourTurn,
          'It is seat ${s.turn}\'s turn, not seat ${action.seat}\'s.');
    }
    final legal = legalActions(s, action.seat);
    if (!legal.allows(action.move)) {
      return PokerRejected(PokerRejectCode.illegalMove,
          '${action.move} is not legal now ($legal).');
    }

    final d = s.toDraft();
    d.stateVersion++;
    d.recentHandResults = [];
    final seat = action.seat;
    switch (action.move) {
      case FoldMove():
        d.folded[seat] = true;
        _record(d, seat, PokerActionKind.fold, 0);
      case CheckMove():
        _record(d, seat, PokerActionKind.check, 0);
      case CallMove():
        final owed = d.currentBet - d.committed[seat];
        final add = owed < d.stacks[seat] ? owed : d.stacks[seat];
        _put(d, seat, add);
        _record(d, seat, PokerActionKind.call, add);
      case BetMove(:final amountTo) || RaiseMove(:final amountTo):
        _betTo(d, seat, amountTo);
      case AllInMove():
        final total = d.committed[seat] + d.stacks[seat];
        if (total <= d.currentBet) {
          final add = d.stacks[seat];
          _put(d, seat, add);
          _record(d, seat, PokerActionKind.call, add);
        } else {
          _betTo(d, seat, total);
        }
    }
    d.actedAt[seat] = d.fullRaises;
    _afterAction(d, seat);
    return PokerAccepted(d.build());
  }

  /// What [seat] is allowed to know (see [PokerSeatView]).
  static PokerSeatView viewFor(PokerState s, int seat) =>
      PokerSeatView.of(s, seat);

  /// Total chips at the table (stacks plus chips in the middle). Constant
  /// for a whole match.
  static int totalChips(PokerState s) =>
      s.stacks.fold(0, (a, b) => a + b) +
      s.totalCommitted.fold(0, (a, b) => a + b);

  // -------------------------------------------------------------------------

  static int _countActive(List<bool> folded, List<bool> allIn,
      {int except = -1}) {
    var n = 0;
    for (var i = 0; i < folded.length; i++) {
      if (i != except && !folded[i] && !allIn[i]) n++;
    }
    return n;
  }

  static int _countIn(List<bool> folded) => folded.where((f) => !f).length;

  static int _nextLive(PokerStateDraft d, int from) {
    final n = d.config.seats;
    for (var i = 1; i <= n; i++) {
      final s = (from + i) % n;
      if (!d.busted[s]) return s;
    }
    throw StateError('No live seat');
  }

  static void _put(PokerStateDraft d, int seat, int chips) {
    d.stacks[seat] -= chips;
    d.committed[seat] += chips;
    d.totalCommitted[seat] += chips;
    if (d.stacks[seat] == 0) d.allIn[seat] = true;
  }

  static void _record(
      PokerStateDraft d, int seat, PokerActionKind kind, int added) {
    d.history.add(PokerActionRecord(
      seat: seat,
      kind: kind,
      street: d.phase,
      amountTo: d.committed[seat],
      added: added,
      allIn: added > 0 && d.allIn[seat],
    ));
  }

  static void _betTo(PokerStateDraft d, int seat, int amountTo) {
    final add = amountTo - d.committed[seat];
    final raiseSize = amountTo - d.currentBet;
    final kind =
        d.currentBet == 0 ? PokerActionKind.bet : PokerActionKind.raise;
    _put(d, seat, add);
    if (raiseSize >= d.lastRaiseSize) {
      d.lastRaiseSize = raiseSize;
      d.fullRaises++;
    }
    d.currentBet = amountTo;
    d.lastAggressor = seat;
    _record(d, seat, kind, add);
  }

  static bool _needsAction(PokerStateDraft d, int s, int active) =>
      !d.folded[s] &&
      !d.allIn[s] &&
      (d.committed[s] < d.currentBet || (d.actedAt[s] < 0 && active >= 2));

  /// Moves the turn on, or ends the street / hand.
  static void _afterAction(PokerStateDraft d, int seat) {
    if (_countIn(d.folded) == 1) {
      _returnUncalled(d);
      _awardUncontested(d);
      return;
    }
    final next = _firstNeedingAction(d, seat);
    if (next != null) {
      d.turn = next;
      return;
    }
    _endStreet(d);
  }

  static int? _firstNeedingAction(PokerStateDraft d, int after) {
    final n = d.config.seats;
    final active = _countActive(d.folded, d.allIn);
    for (var i = 1; i <= n; i++) {
      final s = (after + i) % n;
      if (_needsAction(d, s, active)) return s;
    }
    return null;
  }

  /// Gives back the part of the highest bet on this street that nobody
  /// matched.
  static void _returnUncalled(PokerStateDraft d) {
    var top = -1, topAmt = 0, second = 0;
    for (var s = 0; s < d.config.seats; s++) {
      final c = d.committed[s];
      if (c > topAmt) {
        second = topAmt;
        topAmt = c;
        top = s;
      } else if (c > second) {
        second = c;
      }
    }
    if (top < 0 || topAmt <= second) return;
    final excess = topAmt - second;
    d.committed[top] -= excess;
    d.totalCommitted[top] -= excess;
    d.stacks[top] += excess;
    if (d.stacks[top] > 0) d.allIn[top] = false;
  }

  static void _endStreet(PokerStateDraft d) {
    _returnUncalled(d);
    while (true) {
      for (var s = 0; s < d.config.seats; s++) {
        d.committed[s] = 0;
        d.actedAt[s] = -1;
      }
      d.fullRaises = 0;
      d.currentBet = 0;
      d.lastRaiseSize = d.bigBlind;
      if (d.phase == PokerPhase.river) {
        _showdown(d);
        return;
      }
      _dealStreet(d);
      if (_countActive(d.folded, d.allIn) >= 2) {
        d.lastAggressor = null;
        d.turn = _firstNeedingAction(d, d.button);
        return;
      }
      // Nobody (or only one player) can bet: run the board out.
    }
  }

  static void _dealStreet(PokerStateDraft d) {
    d.deck.removeAt(0); // burn
    switch (d.phase) {
      case PokerPhase.preflop:
        d.board.addAll(d.deck.sublist(0, 3));
        d.deck.removeRange(0, 3);
        d.phase = PokerPhase.flop;
      case PokerPhase.flop:
        d.board.add(d.deck.removeAt(0));
        d.phase = PokerPhase.turn;
      case PokerPhase.turn:
        d.board.add(d.deck.removeAt(0));
        d.phase = PokerPhase.river;
      default:
        throw StateError('Cannot deal after ${d.phase}');
    }
  }

  static void _awardUncontested(PokerStateDraft d) {
    final w = [
      for (var s = 0; s < d.config.seats; s++)
        if (!d.folded[s]) s
    ].single;
    final total = d.totalCommitted.fold(0, (a, b) => a + b);
    final payouts = List.filled(d.config.seats, 0);
    payouts[w] = total;
    _finishHand(
      d,
      endedByFold: true,
      pots: [
        PotResult(
            amount: total,
            eligible: [w],
            winners: [w],
            shares: [total],
            handDescription: null),
      ],
      shown: const [],
      payouts: payouts,
    );
  }

  static void _showdown(PokerStateDraft d) {
    d.phase = PokerPhase.showdown;
    d.turn = null;
    final n = d.config.seats;
    final ranks = <int, HandRank>{
      for (var s = 0; s < n; s++)
        if (!d.folded[s]) s: evaluate7([...d.holeCards[s], ...d.board]),
    };
    // Clockwise from the first seat left of the button.
    List<int> leftOfButton(Iterable<int> seats) {
      final l = seats.toList()
        ..sort((a, b) =>
            ((a - d.button - 1) % n).compareTo((b - d.button - 1) % n));
      return l;
    }

    final payouts = List.filled(n, 0);
    final potResults = <PotResult>[];
    for (final pot in computePots(d.totalCommitted, d.folded)) {
      final best = pot.eligible
          .map((s) => ranks[s]!.value)
          .reduce((a, b) => a > b ? a : b);
      final winners =
          leftOfButton(pot.eligible.where((s) => ranks[s]!.value == best));
      final base = pot.amount ~/ winners.length;
      var odd = pot.amount - base * winners.length;
      final shares = <int>[];
      for (final w in winners) {
        final share = base + (odd > 0 ? 1 : 0);
        if (odd > 0) odd--;
        shares.add(share);
        payouts[w] += share;
      }
      potResults.add(PotResult(
        amount: pot.amount,
        eligible: pot.eligible,
        winners: winners,
        shares: shares,
        handDescription:
            pot.eligible.length > 1 ? HandRank(best).describe() : null,
      ));
    }
    final first = d.lastAggressor != null && !d.folded[d.lastAggressor!]
        ? d.lastAggressor!
        : leftOfButton(ranks.keys).first;
    final order = [
      for (var i = 0; i < n; i++)
        if (ranks.containsKey((first + i) % n)) (first + i) % n,
    ];
    _finishHand(
      d,
      endedByFold: false,
      pots: potResults,
      shown: [
        for (final s in order)
          ShownHand(seat: s, cards: d.holeCards[s], rank: ranks[s]!),
      ],
      payouts: payouts,
    );
  }

  static void _finishHand(
    PokerStateDraft d, {
    required bool endedByFold,
    required List<PotResult> pots,
    required List<ShownHand> shown,
    required List<int> payouts,
  }) {
    final n = d.config.seats;
    d.phase = PokerPhase.handEnd;
    for (var s = 0; s < n; s++) {
      d.stacks[s] += payouts[s];
    }
    // Seats that went out this hand, those who started with fewer chips first.
    final out = [
      for (var s = 0; s < n; s++)
        if (!d.busted[s] && d.stacks[s] == 0) s,
    ]..sort((a, b) {
        final c = d.totalCommitted[a].compareTo(d.totalCommitted[b]);
        return c != 0
            ? c
            : ((a - d.button - 1) % n).compareTo((b - d.button - 1) % n);
      });
    for (final s in out) {
      d.busted[s] = true;
      d.bustOrder.add(s);
    }
    d.lastHandResult = PokerHandResult(
      handNumber: d.handNumber,
      board: d.board,
      endedByFold: endedByFold,
      pots: pots,
      shown: shown,
      contributed: d.totalCommitted,
      payouts: payouts,
      stacksAfter: d.stacks,
      bustedSeats: out,
    );
    d.recentHandResults.add(d.lastHandResult!);
    final live = [
      for (var s = 0; s < n; s++)
        if (!d.busted[s]) s
    ];
    if (live.length == 1) {
      d.phase = PokerPhase.matchEnd;
      d.winner = live.single;
      d.turn = null;
      for (var s = 0; s < n; s++) {
        d.committed[s] = 0;
        d.totalCommitted[s] = 0;
        d.actedAt[s] = -1;
      }
      d.currentBet = 0;
      d.lastAggressor = null;
      return;
    }
    _startHand(d);
  }

  static void _startHand(PokerStateDraft d) {
    final n = d.config.seats;
    d.handNumber++;
    final level = d.config.levelForHand(d.handNumber);
    d.smallBlind = level.small;
    d.bigBlind = level.big;
    d.button = _nextLive(d, d.button);
    final live = [
      for (var s = 0; s < n; s++)
        if (!d.busted[s]) s
    ];
    if (live.length == 2) {
      d.smallBlindSeat = d.button;
      d.bigBlindSeat = _nextLive(d, d.button);
    } else {
      d.smallBlindSeat = _nextLive(d, d.button);
      d.bigBlindSeat = _nextLive(d, d.smallBlindSeat);
    }
    d.phase = PokerPhase.preflop;
    d.board = [];
    d.history = [];
    d.committed = List.filled(n, 0);
    d.totalCommitted = List.filled(n, 0);
    d.folded = List.of(d.busted);
    d.allIn = List.filled(n, false);
    d.actedAt = List.filled(n, -1);
    d.fullRaises = 0;
    d.lastAggressor = null;

    // Deal one card at a time, starting left of the button.
    final deck = pokerShuffledDeck(d.matchSeed, d.handNumber);
    final order = <int>[];
    var s = d.button;
    for (var i = 0; i < live.length; i++) {
      s = _nextLive(d, s);
      order.add(s);
    }
    d.holeCards = List.generate(n, (_) => <PokerCard>[]);
    var k = 0;
    for (var round = 0; round < 2; round++) {
      for (final seat in order) {
        d.holeCards[seat].add(deck[k++]);
      }
    }
    d.deck = deck.sublist(k);

    void post(int seat, int amount, PokerActionKind kind) {
      final a = amount < d.stacks[seat] ? amount : d.stacks[seat];
      _put(d, seat, a);
      _record(d, seat, kind, a);
    }

    post(d.smallBlindSeat, d.smallBlind, PokerActionKind.smallBlind);
    post(d.bigBlindSeat, d.bigBlind, PokerActionKind.bigBlind);
    d.currentBet = d.committed.reduce((a, b) => a > b ? a : b);
    d.lastRaiseSize = d.bigBlind;

    final first = _firstNeedingAction(d, d.bigBlindSeat);
    if (first != null) {
      d.turn = first;
    } else {
      _endStreet(d); // everyone is all-in from the blinds
    }
  }
}
