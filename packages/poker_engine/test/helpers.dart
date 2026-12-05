import 'package:poker_engine/poker_engine.dart';
import 'package:test/test.dart';

/// Applies [move] for [seat] and expects it to be accepted.
PokerState act(PokerState s, int seat, PokerMove move) {
  final r = PokerEngine.apply(
      s, PokerAction(seat: seat, move: move, expectedVersion: s.stateVersion));
  if (r is PokerRejected) {
    fail('Expected $move by seat $seat to be accepted: $r');
  }
  return (r as PokerAccepted).state;
}

/// Applies [move] for [seat] and expects it to be rejected.
PokerRejected reject(PokerState s, int seat, PokerMove move,
    [PokerRejectCode? code]) {
  final r = PokerEngine.apply(
      s, PokerAction(seat: seat, move: move, expectedVersion: s.stateVersion));
  if (r is PokerAccepted) fail('Expected $move by seat $seat to be rejected');
  final rej = r as PokerRejected;
  if (code != null) expect(rej.code, code, reason: rej.reason);
  return rej;
}

/// A new match whose first hand is rigged: [holes] (codes, one string per
/// seat, e.g. 'AS AH') replace the dealt hole cards, [board] (5 codes) is
/// what the flop/turn/river will be, and [stacks] (total chips per seat
/// before the blinds) replaces the 1000-chip stacks. [button] picks the
/// dealer seat (the blinds follow it).
PokerState rigged({
  required int seats,
  int? button,
  List<String>? holes,
  String? board,
  List<int>? stacks,
  int seed = 7,
}) {
  // Find a seed whose first button is the requested one.
  var s =
      PokerEngine.newMatch(matchSeed: seed, config: PokerConfig(seats: seats));
  var tries = seed;
  while (button != null && s.button != button) {
    s = PokerEngine.newMatch(
        matchSeed: ++tries, config: PokerConfig(seats: seats));
  }
  final d = s.toDraft();
  if (stacks != null) {
    final total = List.generate(seats, (i) => stacks[i]);
    // Re-post the blinds against the new stacks.
    for (var i = 0; i < seats; i++) {
      d.stacks[i] = total[i];
      d.committed[i] = 0;
      d.totalCommitted[i] = 0;
      d.allIn[i] = false;
    }
    d.history = [];
    void post(int seat, int amount, PokerActionKind kind) {
      final a = amount < d.stacks[seat] ? amount : d.stacks[seat];
      d.stacks[seat] -= a;
      d.committed[seat] += a;
      d.totalCommitted[seat] += a;
      if (d.stacks[seat] == 0) d.allIn[seat] = true;
      d.history.add(PokerActionRecord(
          seat: seat,
          kind: kind,
          street: PokerPhase.preflop,
          amountTo: d.committed[seat],
          added: a,
          allIn: d.allIn[seat]));
    }

    post(d.smallBlindSeat, d.smallBlind, PokerActionKind.smallBlind);
    post(d.bigBlindSeat, d.bigBlind, PokerActionKind.bigBlind);
    d.currentBet = d.committed.reduce((a, b) => a > b ? a : b);
  }
  if (holes != null) {
    d.holeCards = [for (final h in holes) pokerCards(h)];
  }
  if (board != null) {
    final b = pokerCards(board);
    final used = {...b, for (final h in d.holeCards) ...h};
    final rest = PokerCard.fullDeck.where((c) => !used.contains(c)).toList();
    // burn, flop x3, burn, turn, burn, river
    d.deck = [
      rest[0],
      b[0],
      b[1],
      b[2],
      rest[1],
      b[3],
      rest[2],
      b[4],
      ...rest.sublist(3)
    ];
  }
  return d.build();
}

int sum(Iterable<int> l) => l.fold(0, (a, b) => a + b);
