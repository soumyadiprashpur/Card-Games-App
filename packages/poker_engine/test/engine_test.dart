import 'package:poker_engine/poker_engine.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  group('blinds and order', () {
    test(
        'heads-up: button posts the small blind and acts first preflop, last after',
        () {
      var s = rigged(seats: 2, button: 0);
      expect(s.smallBlindSeat, 0);
      expect(s.bigBlindSeat, 1);
      expect(s.committed, [10, 20]);
      expect(s.turn, 0);
      s = act(s, 0, const CallMove());
      expect(s.turn, 1, reason: 'big blind has the option');
      expect(PokerEngine.legalActions(s, 1).canCheck, isTrue);
      s = act(s, 1, const CheckMove());
      expect(s.phase, PokerPhase.flop);
      expect(s.board, hasLength(3));
      expect(s.turn, 1, reason: 'big blind acts first after the flop');
      s = act(s, 1, const CheckMove());
      expect(s.turn, 0);
    });

    test('heads-up: the button moves every hand', () {
      var s = rigged(seats: 2, button: 1);
      s = act(s, 1, const CallMove()); // SB = button 1 limps
      s = act(s, 0, const RaiseMove(60));
      s = act(s, 1, const FoldMove());
      expect(s.handNumber, 2);
      expect(s.button, 0);
      expect(s.smallBlindSeat, 0);
      expect(s.turn, 0);
    });

    test('4 seats: SB, BB left of the button, UTG first; postflop SB first',
        () {
      var s = rigged(seats: 4, button: 0);
      expect([s.smallBlindSeat, s.bigBlindSeat, s.turn], [1, 2, 3]);
      expect(s.history.map((h) => h.kind),
          [PokerActionKind.smallBlind, PokerActionKind.bigBlind]);
      s = act(s, 3, const CallMove());
      s = act(s, 0, const CallMove());
      s = act(s, 1, const CallMove());
      s = act(s, 2, const CheckMove());
      expect(s.phase, PokerPhase.flop);
      expect(s.turn, 1);
      expect(s.pots.single.amount, 80);
    });

    test('3 seats: the button is first to act preflop', () {
      final s = rigged(seats: 3, button: 2);
      expect([s.smallBlindSeat, s.bigBlindSeat, s.turn], [0, 1, 2]);
    });

    test('blinds rise every 10 hands', () {
      const c = PokerConfig();
      expect(c.levelForHand(1), const BlindLevel(10, 20));
      expect(c.levelForHand(10), const BlindLevel(10, 20));
      expect(c.levelForHand(11), const BlindLevel(15, 30));
      expect(c.levelForHand(71), const BlindLevel(200, 400));
      final last = c.levels.last;
      expect(
          c.level(c.levels.length), BlindLevel(last.small * 2, last.big * 2));
      var s = rigged(seats: 2, button: 0);
      for (var i = 0; i < 10; i++) {
        s = act(s, s.turn!, const FoldMove());
      }
      expect(s.handNumber, 11);
      expect([s.smallBlind, s.bigBlind], [15, 30]);
    });
  });

  group('raising', () {
    test('min-raise is the last full raise size', () {
      var s = rigged(seats: 6, button: 0); // SB 1, BB 2, UTG 3
      var legal = PokerEngine.legalActions(s, 3);
      expect(legal.raise!.kind, RaiseKind.raise);
      expect(legal.raise!.min, 40);
      expect(legal.raise!.max, 1000);
      reject(s, 3, const RaiseMove(39), PokerRejectCode.illegalMove);
      s = act(s, 3, const RaiseMove(70)); // raise by 50
      expect(s.minRaiseTo, 120);
      reject(s, 4, const RaiseMove(119), PokerRejectCode.illegalMove);
      s = act(s, 4, const RaiseMove(200)); // raise by 130
      expect(s.minRaiseTo, 330);
      s = act(s, 5, const FoldMove());
      s = act(s, 0, const FoldMove());
      s = act(s, 1, const FoldMove());
      s = act(s, 2, const FoldMove());
      s = act(s, 3, const CallMove());
      expect(s.phase, PokerPhase.flop);
      legal = PokerEngine.legalActions(s, s.turn!);
      expect(legal.raise!.kind, RaiseKind.bet);
      expect(legal.raise!.min, 20, reason: 'minimum bet is the big blind');
      expect(legal.canFold, isFalse);
      expect(legal.canCheck, isTrue);
    });

    test('a short all-in raise does not reopen betting for players who acted',
        () {
      // 4 seats, button 0: SB 1, BB 2, UTG 3. SB has only 150 chips.
      var s = rigged(seats: 4, button: 0, stacks: [1000, 150, 1000, 1000]);
      s = act(s, 3, const RaiseMove(100)); // full raise of 80
      s = act(s, 0, const CallMove());
      s = act(s, 1, const AllInMove()); // to 150: a raise of only 50
      expect(s.currentBet, 150);
      expect(s.minRaiseTo, 230, reason: 'min raise is still +80');
      // BB has not acted yet: may raise.
      var legal = PokerEngine.legalActions(s, 2);
      expect(legal.raise, isNotNull);
      expect(legal.raise!.min, 230);
      s = act(s, 2, const CallMove());
      // UTG and the button already acted: call or fold only.
      legal = PokerEngine.legalActions(s, 3);
      expect(s.turn, 3);
      expect(legal.raise, isNull);
      expect(legal.canAllIn, isFalse);
      expect(legal.callAmount, 50);
      reject(s, 3, const RaiseMove(300), PokerRejectCode.illegalMove);
      reject(s, 3, const AllInMove(), PokerRejectCode.illegalMove);
      s = act(s, 3, const CallMove());
      expect(PokerEngine.legalActions(s, 0).raise, isNull);
      s = act(s, 0, const CallMove());
      expect(s.phase, PokerPhase.flop);
      expect(s.pots.single.amount, 600);
    });

    test('a full all-in raise does reopen betting', () {
      var s = rigged(seats: 3, button: 0, stacks: [1000, 1000, 200]);
      // 3 seats, button 0 acts first preflop; SB 1, BB 2.
      s = act(s, 0, const RaiseMove(60)); // +40
      s = act(s, 1, const CallMove());
      s = act(s, 2, const AllInMove()); // to 200: +140, a full raise
      final legal = PokerEngine.legalActions(s, 0);
      expect(legal.raise, isNotNull);
      expect(legal.raise!.min, 340);
    });

    test('nobody left to raise against: call only', () {
      var s = rigged(seats: 2, button: 0, stacks: [1000, 300]);
      s = act(s, 0, const RaiseMove(60));
      s = act(s, 1, const AllInMove());
      final legal = PokerEngine.legalActions(s, 0);
      expect(legal.raise, isNull);
      expect(legal.callAmount, 240);
      expect(legal.moves, [const FoldMove(), const CallMove()]);
    });

    test('presets: half pot, three quarters, pot, all-in (clamped)', () {
      var s = rigged(seats: 4, button: 0);
      s = act(s, 3, const CallMove());
      s = act(s, 0, const CallMove());
      s = act(s, 1, const CallMove());
      s = act(s, 2, const CheckMove()); // pot 80
      final legal = PokerEngine.legalActions(s, 1);
      expect([for (final p in legal.presets) p.amountTo], [40, 60, 80, 980]);
      expect(legal.presets.first.move, const BetMove(40));
      s = act(s, 1, const BetMove(80));
      // Facing 80 into 160: pot raise = 80 + (160 + 80) = 320.
      final l2 = PokerEngine.legalActions(s, 2);
      expect([for (final p in l2.presets) p.amountTo], [200, 260, 320, 980]);
      for (final m in l2.moves) {
        expect(l2.allows(m), isTrue, reason: '$m');
      }
    });
  });

  group('rejections', () {
    test('illegal moves are rejected', () {
      var s = rigged(seats: 4, button: 0);
      reject(s, 0, const CallMove(), PokerRejectCode.notYourTurn);
      reject(s, 9, const CallMove(), PokerRejectCode.notYourTurn);
      reject(s, 3, const CheckMove(), PokerRejectCode.illegalMove);
      reject(s, 3, const BetMove(100), PokerRejectCode.illegalMove);
      reject(s, 3, const RaiseMove(1001), PokerRejectCode.illegalMove);
      final stale = PokerEngine.apply(
          s,
          PokerAction(
              seat: 3,
              move: const CallMove(),
              expectedVersion: s.stateVersion + 1));
      expect((stale as PokerRejected).code, PokerRejectCode.wrongVersion);
      s = act(s, 3, const CallMove());
      s = act(s, 0, const CallMove());
      s = act(s, 1, const CallMove());
      reject(s, 2, const FoldMove(), PokerRejectCode.illegalMove); // may check
      reject(s, 2, const CallMove(), PokerRejectCode.illegalMove);
    });

    test('the finished match rejects everything', () {
      var s = rigged(seats: 2, button: 0, stacks: [1000, 20]);
      // BB is all-in from the blind; SB calls.
      s = act(s, 0, const CallMove());
      expect(s.handNumber > 1 || s.phase == PokerPhase.matchEnd, isTrue);
      while (s.phase != PokerPhase.matchEnd) {
        s = act(
            s,
            s.turn!,
            PokerEngine.legalActions(s, s.turn!).canCall
                ? const CallMove()
                : const AllInMove());
      }
      expect(s.winner, isNotNull);
      expect(s.stacks[s.winner!], 1020);
      expect(s.turn, isNull);
      reject(s, 0, const CheckMove(), PokerRejectCode.matchOver);
    });
  });

  group('showdown and pots', () {
    test('three all-ins of different sizes make two side pots', () {
      // Seats: 0 (button) 1000, 1 (SB) 100, 2 (BB) 300, 3 (UTG) 600.
      // Seat 1 has the best hand, seat 2 second best, seat 3 third.
      var s = rigged(
        seats: 4,
        button: 0,
        stacks: [1000, 100, 300, 600],
        holes: ['7C 2D', 'AS AH', 'KS KH', 'QS QH'],
        board: '3C 8D 9S 4H JD',
      );
      final total = PokerEngine.totalChips(s);
      s = act(s, 3, const AllInMove()); // 600
      s = act(s, 0, const CallMove()); // 600
      s = act(s, 1, const AllInMove()); // 100 (call for less)
      s = act(s, 2, const AllInMove()); // 300 (call for less)
      final r = s.lastHandResult!;
      expect(r.handNumber, 1);
      expect(r.endedByFold, isFalse);
      expect(r.board, pokerCards('3C 8D 9S 4H JD'));
      expect([for (final p in r.pots) p.amount], [400, 600, 600]);
      expect([
        for (final p in r.pots) p.eligible
      ], [
        [0, 1, 2, 3],
        [0, 2, 3],
        [0, 3],
      ]);
      expect([
        for (final p in r.pots) p.winners
      ], [
        [1],
        [2],
        [3],
      ]);
      expect(r.pots[0].handDescription, 'Pair of Aces');
      expect(r.payouts, [0, 400, 600, 600]);
      expect(r.contributed, [600, 100, 300, 600]);
      expect(r.net, [-600, 300, 300, 0]);
      expect(r.bustedSeats, isEmpty);
      expect(r.stacksAfter, [400, 400, 600, 600]);
      expect(r.shown.map((h) => h.seat).toSet(), {0, 1, 2, 3});
      expect(r.shown.first.seat, 3, reason: 'last aggressor shows first');
      expect(sum(s.stacks) + sum(s.totalCommitted), total);
    });

    test('POKER-RULES.md worked example 2: folded chips stay in the side pot',
        () {
      // Gus = seat 0 (button), Eve = seat 1 (SB, 150 chips), Finn = seat 2 (BB).
      var s = rigged(
        seats: 3,
        button: 0,
        stacks: [1000, 150, 1000],
        holes: ['3D 4D', 'KS QS', 'AH 2C'],
        board: 'KD QH 7C 8S 2D',
      );
      s = act(s, 0, const RaiseMove(100));
      s = act(s, 1, const CallMove());
      s = act(s, 2, const CallMove());
      expect(s.pots.single.amount, 300);
      s = act(s, 1, const AllInMove()); // Eve: 50
      s = act(s, 2, const RaiseMove(250)); // Finn
      s = act(s, 0, const CallMove()); // Gus
      expect([for (final p in s.pots) p.amount], [450, 400]);
      expect(s.turn, 2, reason: 'Eve is all-in; Finn acts first on the turn');
      s = act(s, 2, const BetMove(300));
      s = act(s, 0, const FoldMove());
      final r = s.lastHandResult!;
      expect([for (final p in r.pots) p.amount], [450, 400]);
      expect([
        for (final p in r.pots) p.eligible
      ], [
        [1, 2],
        [2],
      ]);
      expect([
        for (final p in r.pots) p.winners
      ], [
        [1],
        [2],
      ]);
      expect(r.contributed, [350, 150, 350]);
      expect(r.pots[0].handDescription, 'Two pair, Kings and Queens');
      expect(r.pots[1].handDescription, isNull);
      expect(r.shown.map((h) => h.seat), [2, 1],
          reason: 'Finn bet last, so he shows first');
    });

    test('short stacks bust, in order of chips', () {
      var s = rigged(
        seats: 4,
        button: 0,
        stacks: [1000, 100, 300, 600],
        holes: ['AS AH', '7C 2D', '8C 3D', 'KS KH'],
        board: '4C 9D JS 5H QD',
      );
      s = act(s, 3, const AllInMove());
      s = act(s, 0, const AllInMove()); // covers everyone
      s = act(s, 1, const AllInMove());
      s = act(s, 2, const AllInMove());
      final r = s.lastHandResult!;
      expect(r.payouts, [1600, 0, 0, 0]);
      expect(r.bustedSeats, [1, 2, 3]);
      expect(s.phase, PokerPhase.matchEnd);
      expect(s.winner, 0);
      expect(s.bustOrder, [1, 2, 3]);
      expect(s.stacks, [2000, 0, 0, 0]);
    });

    test('split pot between two of three players', () {
      // Board makes a straight for everyone; 3 players share a 75-chip pot.
      var s = rigged(
        seats: 3,
        button: 0,
        holes: ['2C 3D', '2D 3C', '2H 3H'],
        board: 'TS JD QC KH AS',
      );
      // Button 0 acts first.
      s = act(s, 0, const CallMove()); // 20
      s = act(s, 1, const CallMove()); // 20
      s = act(s, 2, const CheckMove());
      // Flop: SB first.
      s = act(s, 1, const BetMove(25));
      s = act(s, 2, const CallMove());
      s = act(s, 0, const FoldMove());
      // Turn.
      s = act(s, 1, const BetMove(25));
      s = act(s, 2, const RaiseMove(51));
      s = act(s, 1, const CallMove());
      s = act(s, 1, const CheckMove());
      s = act(s, 2, const CheckMove());
      final r = s.lastHandResult!;
      // 60 preflop + 50 flop + 102 turn = 212: an even split of 106.
      expect(r.pots.single.amount, 212);
      expect(r.pots.single.winners, [1, 2]);
      expect(r.pots.single.shares, [106, 106]);
      expect(r.pots.single.handDescription, 'Straight, Ace high');
    });

    test('odd chip to the first winner left of the button', () {
      var s = rigged(
        seats: 3,
        button: 1,
        holes: ['AC 3D', '2D 3C', 'AH 4H'],
        board: 'TS JD QC KH 5S',
      );
      // Button 1 first; SB 2, BB 0.
      s = act(s, 1, const RaiseMove(41));
      s = act(s, 2, const CallMove());
      s = act(s, 0, const CallMove());
      // 123 in the pot; check it down.
      for (var i = 0; i < 9; i++) {
        s = act(s, s.turn!, const CheckMove());
      }
      final r = s.lastHandResult!;
      expect(r.pots.single.amount, 123);
      expect(r.pots.single.winners, [2, 0]);
      expect(r.pots.single.shares, [62, 61]);
      expect(r.payouts, [61, 0, 62]);
      expect(r.handNumber, 1);
    });

    test('heads-up split', () {
      var s = rigged(
        seats: 2,
        button: 0,
        holes: ['2C 3D', '2D 3C'],
        board: 'TS JD QC KH AS',
        stacks: [1000, 1000],
      );
      s = act(s, 0, const RaiseMove(41)); // pot 82 after call
      s = act(s, 1, const CallMove());
      s = act(s, 1, const BetMove(21));
      s = act(s, 0, const CallMove()); // pot 124
      s = act(s, 1, const BetMove(25));
      s = act(s, 0, const CallMove()); // 174
      s = act(s, 1, const BetMove(21));
      s = act(s, 0, const CallMove()); // 216
      final r = s.lastHandResult!;
      expect(r.pots.single.amount, 216);
      expect(r.pots.single.winners, [1, 0]);
      expect(r.pots.single.shares, [108, 108]);
    });

    test('everyone folds: the uncalled raise comes back, no cards shown', () {
      var s = rigged(seats: 4, button: 0);
      s = act(s, 3, const RaiseMove(60));
      s = act(s, 0, const FoldMove());
      s = act(s, 1, const FoldMove());
      s = act(s, 2, const FoldMove());
      final r = s.lastHandResult!;
      expect(r.endedByFold, isTrue);
      expect(r.shown, isEmpty);
      expect(r.pots.single.amount, 50); // 10 + 20 + 20 matched
      expect(r.payouts[3], 50);
      expect(r.net, [0, -10, -20, 30]);
      expect(r.pots.single.handDescription, isNull);
      expect(s.handNumber, 2);
      expect(s.history.length, 2, reason: 'new hand: only the blinds');
    });

    test('uncalled part of an all-in is returned before the showdown', () {
      var s = rigged(
        seats: 2,
        button: 0,
        stacks: [1000, 300],
        holes: ['AS AH', 'KS KH'],
        board: '2C 7D 9S 4H JD',
      );
      s = act(s, 0, const AllInMove());
      s = act(s, 1, const CallMove());
      final r = s.lastHandResult!;
      expect(r.pots.single.amount, 600);
      expect(r.contributed, [300, 300]);
      expect(s.phase, PokerPhase.matchEnd);
      expect(s.winner, 0);
    });
  });

  test('hands that need no decisions are played out and all reported', () {
    // Seat 1 is left with 5 chips after hand 1, so in hand 2 it is all-in
    // from the small blind and the hand runs out by itself.
    var s = rigged(
      seats: 2,
      button: 0,
      stacks: [1000, 25],
      holes: ['AS AH', '7C 2D'],
      board: 'KC 9D 4S 3H JD',
    );
    s = act(s, 0, const CallMove());
    s = act(s, 1, const CheckMove());
    for (var i = 0; i < 5; i++) {
      s = act(s, s.turn!, const CheckMove());
      expect(s.recentHandResults, isEmpty);
    }
    s = act(s, s.turn!, const CheckMove()); // river check ends hand 1
    expect(s.recentHandResults.length, greaterThanOrEqualTo(2));
    expect(s.recentHandResults.first.handNumber, 1);
    expect(s.recentHandResults.first.payouts, [40, 0]);
    expect(s.recentHandResults[1].handNumber, 2);
    expect(s.recentHandResults[1].endedByFold, isFalse);
    expect(s.recentHandResults.last, same(s.lastHandResult));
    for (var i = 1; i < s.recentHandResults.length; i++) {
      expect(s.recentHandResults[i].handNumber,
          s.recentHandResults[i - 1].handNumber + 1);
    }
    // The next accepted action clears the list.
    if (s.phase != PokerPhase.matchEnd) {
      final l = PokerEngine.legalActions(s, s.turn!);
      s = act(s, s.turn!, l.canCheck ? const CheckMove() : const CallMove());
      expect(
          s.recentHandResults.length <= 1 ||
              s.recentHandResults.first.handNumber > 2,
          isTrue);
    }
  });

  test('state round-trips through JSON', () {
    var s = rigged(seats: 4, button: 0);
    s = act(s, 3, const RaiseMove(60));
    s = act(s, 0, const CallMove());
    final j = s.toJson();
    final back = PokerState.fromJson(j);
    expect(back.toJson(), j);
    expect(
        () => PokerState.fromJson({...j, 'format': 2}), throwsFormatException);
  });
}
