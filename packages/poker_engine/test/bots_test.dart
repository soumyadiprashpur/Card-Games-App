import 'dart:isolate';

import 'package:poker_engine/poker_engine.dart';
import 'package:test/test.dart';

import 'helpers.dart';

PokerMove decide(PokerState s, PokerBot bot) => pokerBotAction(s, bot).move;

void main() {
  group('HardPokerBot', () {
    test('beats EasyPokerBot heads-up (200 seeded matches)', () {
      var wins = 0;
      for (var seed = 1; seed <= 100; seed++) {
        for (final hardSeat in [0, 1]) {
          final bots = <PokerBot>[const EasyPokerBot(), const EasyPokerBot()];
          bots[hardSeat] = const HardPokerBot();
          final s = playOutPoker(
              PokerEngine.newMatch(
                  matchSeed: seed, config: const PokerConfig(seats: 2)),
              bots);
          if (s.winner == hardSeat) wins++;
        }
      }
      print('Hard beat Easy heads-up in $wins of 200 matches');
      // Measured about 75% over 1000 matches; a fair coin would give 100.
      expect(wins, greaterThanOrEqualTo(130), reason: 'Hard won $wins of 200');
    });

    test('wins far more than its share against five Easy bots (60 matches)',
        () {
      var wins = 0;
      for (var seed = 1; seed <= 60; seed++) {
        final hardSeat = seed % 6;
        final bots = List<PokerBot>.filled(6, const EasyPokerBot());
        bots[hardSeat] = const HardPokerBot();
        final s = playOutPoker(
            PokerEngine.newMatch(
                matchSeed: seed, config: const PokerConfig(seats: 6)),
            bots);
        if (s.winner == hardSeat) wins++;
      }
      print('Hard won $wins of 60 six-seat matches against Easy bots');
      // A fair share is 10 of 60; measured about 40% over 300 matches.
      expect(wins, greaterThanOrEqualTo(15), reason: 'Hard won $wins of 60');
    });

    test('short-stacked and first in: all-in or fold, never a small raise', () {
      for (var seed = 0; seed < 60; seed++) {
        final s = rigged(
            seats: 4, button: 0, stacks: [200, 1000, 1000, 1000], seed: seed);
        // 4 seats, button 0: UTG 3 acts first; let it fold so the button
        // (10 big blinds) is first in.
        final s2 = act(s, 3, const FoldMove());
        final m = decide(s2, const HardPokerBot());
        expect(m is AllInMove || m is FoldMove, isTrue,
            reason: '$m with ${s2.holeCards[0]}');
      }
    });

    test('calls an all-in with aces, folds seven-deuce', () {
      for (final (hole, shouldCall) in [('AS AH', true), ('7C 2D', false)]) {
        var s = rigged(
          seats: 2,
          button: 0,
          holes: ['KD QD', hole],
        );
        s = act(s, 0, const AllInMove());
        final m = decide(s, const HardPokerBot());
        expect(m is CallMove || m is AllInMove, shouldCall,
            reason: '$hole: $m');
      }
    });

    test('value-bets the nuts on the river and folds air to a big bet', () {
      var s = rigged(
        seats: 2,
        button: 0,
        holes: ['7C 2D', 'AS KS'],
        board: 'QS JS TS 4H 3D',
      );
      s = act(s, 0, const CallMove());
      s = act(s, 1, const CheckMove());
      for (var i = 0; i < 4; i++) {
        s = act(s, s.turn!, const CheckMove());
      }
      // River: seat 1 (royal flush) acts first.
      expect(s.phase, PokerPhase.river);
      expect(s.turn, 1);
      final m = decide(s, const HardPokerBot());
      expect(m is BetMove || m is AllInMove, isTrue, reason: '$m');
      s = act(s, 1, const BetMove(40));
      final reply = decide(s, const HardPokerBot());
      expect(reply, const FoldMove());
    });

    test('decides fast (desktop)', () {
      final times = <int>[];
      var s = PokerEngine.newMatch(
          matchSeed: 77, config: const PokerConfig(seats: 6));
      const hard = HardPokerBot();
      for (var i = 0; i < 400 && s.phase != PokerPhase.matchEnd; i++) {
        final sw = Stopwatch()..start();
        final a = pokerBotAction(s, hard);
        times.add(sw.elapsedMicroseconds);
        s = (PokerEngine.apply(s, a) as PokerAccepted).state;
      }
      times.sort();
      final avg = times.reduce((a, b) => a + b) / times.length / 1000;
      printOnFailure('avg ${avg}ms max ${times.last / 1000}ms');
      expect(avg, lessThan(50));
      expect(times.last / 1000, lessThan(300));
    });
  });

  group('EasyPokerBot', () {
    test('is loose-passive: plays many hands, rarely raises', () {
      var decisions = 0,
          voluntary = 0,
          raises = 0,
          postflopFolds = 0,
          postflopFacing = 0;
      for (var seed = 1; seed <= 10; seed++) {
        var s = PokerEngine.newMatch(
            matchSeed: seed, config: const PokerConfig(seats: 6));
        while (s.phase != PokerPhase.matchEnd) {
          final a = pokerBotAction(s, const EasyPokerBot());
          final legal = PokerEngine.legalActions(s, a.seat);
          if (s.phase == PokerPhase.preflop && legal.canFold) {
            decisions++;
            if (a.move is! FoldMove) voluntary++;
            if (a.move is RaiseMove || a.move is AllInMove) raises++;
          } else if (s.phase != PokerPhase.preflop && legal.canFold) {
            postflopFacing++;
            if (a.move is FoldMove) postflopFolds++;
          }
          s = (PokerEngine.apply(s, a) as PokerAccepted).state;
        }
      }
      final vpip = voluntary / decisions, raiseRate = raises / decisions;
      print(
          'Easy: plays ${(100 * vpip).round()}% of hands facing a bet preflop, '
          'raises ${(100 * raiseRate).round()}%, folds ${(100 * postflopFolds / postflopFacing).round()}% '
          'to postflop bets');
      expect(vpip, greaterThan(0.4));
      expect(raiseRate, lessThan(0.1));
    });
  });

  test('bots are const and run inside Isolate.run', () async {
    final s =
        PokerEngine.newMatch(matchSeed: 1, config: const PokerConfig(seats: 6));
    final view = PokerEngine.viewFor(s, s.turn!);
    for (final bot in const <PokerBot>[HardPokerBot(), EasyPokerBot()]) {
      final local =
          bot.choose(view, view.legal, pokerBotRng(1, s.stateVersion, s.turn!));
      final remote = await Isolate.run(() => bot.choose(
          view, view.legal, pokerBotRng(1, s.stateVersion, s.turn!)));
      expect(remote, local);
      expect(view.legal.allows(remote), isTrue);
    }
  });
}
