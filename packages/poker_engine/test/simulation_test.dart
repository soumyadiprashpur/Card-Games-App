// Seeded random-play simulation with invariant checks.
import 'package:poker_engine/poker_engine.dart';
import 'package:test/test.dart';

/// Checks the invariants that must hold in every resting state.
void checkInvariants(PokerState s, int totalChips) {
  final chips = PokerEngine.totalChips(s);
  if (chips != totalChips) {
    throw StateError('Chips not conserved: $chips != $totalChips');
  }
  for (var i = 0; i < s.config.seats; i++) {
    if (s.stacks[i] < 0) throw StateError('Negative stack at seat $i');
    if (s.committed[i] > s.totalCommitted[i]) {
      throw StateError('committed > total');
    }
  }
  if (s.phase == PokerPhase.matchEnd) {
    if (s.winner == null || s.stacks[s.winner!] != totalChips) {
      throw StateError('Match ended without a winner holding all chips');
    }
    if (s.bustOrder.length != s.config.seats - 1) {
      throw StateError('bustOrder incomplete');
    }
    return;
  }
  // Every card is unique: hole cards, board and undealt deck add up to 52.
  final all = <PokerCard>[
    for (final h in s.holeCards) ...h,
    ...s.board,
    ...s.deck,
  ];
  final live = s.liveSeats.length;
  if (all.toSet().length != all.length) throw StateError('Duplicate card');
  final burns = switch (s.board.length) { 0 => 0, 3 => 1, 4 => 2, _ => 3 };
  if (all.length + burns != 52) throw StateError('Cards lost: ${all.length}');
  if (s.holeCards.where((h) => h.length == 2).length != live) {
    throw StateError('Hole cards not dealt to every live seat');
  }
  final turn = s.turn;
  if (turn == null) throw StateError('No one to act');
  if (s.folded[turn] || s.allIn[turn]) {
    throw StateError('Folded/all-in seat on turn');
  }
  final legal = PokerEngine.legalActions(s, turn);
  if (legal.isEmpty) throw StateError('Seat $turn has no legal move');
  for (final m in legal.moves) {
    if (!legal.allows(m)) throw StateError('Listed move $m not allowed');
  }
  for (var seat = 0; seat < s.config.seats; seat++) {
    if (seat != turn && !PokerEngine.legalActions(s, seat).isEmpty) {
      throw StateError('Seat $seat may act out of turn');
    }
  }
  if (s.folded.where((f) => !f).length < 2) {
    throw StateError('Hand should have ended');
  }
}

void main() {
  test(
      '10,000 random matches: chips conserved, no exceptions, every match ends',
      () {
    var hands = 0, showdowns = 0, splitPots = 0, sidePots = 0, actions = 0;
    for (var seed = 0; seed < 10000; seed++) {
      final seats = 2 + seed % 9;
      var s = PokerEngine.newMatch(
          matchSeed: seed, config: PokerConfig(seats: seats));
      final total = s.config.totalChips;
      checkInvariants(s, total);
      var guard = 0;
      while (s.phase != PokerPhase.matchEnd) {
        if (++guard > 100000) fail('Match $seed did not end');
        final prevHand = s.handNumber;
        final r =
            PokerEngine.apply(s, pokerBotAction(s, const RandomPokerBot()));
        if (r is PokerRejected) fail('Seed $seed: random move rejected: $r');
        s = (r as PokerAccepted).state;
        actions++;
        checkInvariants(s, total);
        if (s.handNumber != prevHand || s.phase == PokerPhase.matchEnd) {
          hands++;
          final res = s.lastHandResult!;
          if (!res.endedByFold) showdowns++;
          if (res.pots.length > 1) sidePots++;
          if (res.pots.any((p) => p.winners.length > 1)) splitPots++;
          final paid = res.payouts.fold(0, (a, b) => a + b);
          final put = res.contributed.fold(0, (a, b) => a + b);
          expect(paid, put, reason: 'seed $seed: payouts equal the pot');
          expect(res.totalPot, put);
        }
      }
      checkInvariants(s, total);
    }
    // The random play must actually exercise the interesting paths.
    expect(showdowns, greaterThan(1000));
    expect(sidePots, greaterThan(100));
    expect(splitPots, greaterThan(10));
    printOnFailure('hands $hands actions $actions');
  });

  test('bot matches at every table size end with one winner', () {
    for (var seats = 2; seats <= 10; seats++) {
      for (var seed = 0; seed < 4; seed++) {
        final bots = <PokerBot>[
          for (var i = 0; i < seats; i++)
            switch ((i + seed) % 4) {
              0 => const HardPokerBot(),
              1 => const EasyPokerBot(),
              2 => const TagPokerBot(),
              _ => const CallingStationPokerBot(),
            },
        ];
        final s = playOutPoker(
            PokerEngine.newMatch(
                matchSeed: 100 + seed, config: PokerConfig(seats: seats)),
            bots);
        expect(s.phase, PokerPhase.matchEnd);
        expect(s.stacks[s.winner!], seats * 1000);
      }
    }
  });
}
