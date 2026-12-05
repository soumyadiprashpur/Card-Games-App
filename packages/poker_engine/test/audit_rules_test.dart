// Adversarial audit of the rules engine against docs/POKER-RULES.md.
//
// Two parts: directed scenarios (one per rule), and a random-play fuzzer
// that checks every state against an independent model of the betting
// rules, an independent side-pot payout, chip conservation, JSON round
// trips and seat views.
import 'dart:convert';

import 'package:poker_engine/poker_engine.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  directed();
  group('fuzz', () {
    test('random play at 2-10 seats obeys the model', () {
      var hands = 0, showdowns = 0, splitPots = 0, sidePots = 0;
      for (var seed = 1; seed <= 1200; seed++) {
        final seats = 2 + seed % 9;
        final config = PokerConfig(
          seats: seats,
          startingStack: [100, 250, 1000, 37][seed % 4],
          levels: const [
            BlindLevel(5, 10),
            BlindLevel(15, 30),
            BlindLevel(25, 50)
          ],
          handsPerLevel: 3 + seed % 5,
        );
        var s = PokerEngine.newMatch(matchSeed: seed * 7919, config: config);
        final rng = PokerRng(seed);
        checkState(s, config);
        var steps = 0;
        while (s.phase != PokerPhase.matchEnd) {
          expect(++steps, lessThan(20000), reason: 'match never ends');
          final seat = s.turn!;
          final legal = PokerEngine.legalActions(s, seat);
          checkLegalAgainstModel(s, legal);
          // Every listed move is legal; amounts just outside the range not.
          for (final m in legal.moves) {
            expect(PokerEngine.apply(s, PokerAction(seat: seat, move: m)),
                isA<PokerAccepted>(),
                reason: '$m listed but rejected');
          }
          final r = legal.raise;
          if (r != null) {
            final mk = r.kind == RaiseKind.bet ? BetMove.new : RaiseMove.new;
            for (final bad in [r.min - 1, r.max + 1]) {
              expect(
                  PokerEngine.apply(s, PokerAction(seat: seat, move: mk(bad))),
                  isA<PokerRejected>(),
                  reason: '$bad outside ${r.min}..${r.max}');
            }
            final other = r.kind == RaiseKind.bet ? RaiseMove.new : BetMove.new;
            expect(
                PokerEngine.apply(
                    s, PokerAction(seat: seat, move: other(r.min))),
                isA<PokerRejected>());
          }
          for (var o = 0; o < seats; o++) {
            if (o == seat) continue;
            expect(
                PokerEngine.apply(
                    s, PokerAction(seat: o, move: const FoldMove())),
                isA<PokerRejected>());
          }
          final move = pickMove(legal, rng);
          final prev = s;
          s = act(s, seat, move);
          checkTurnOrder(prev, seat, s);
          var button = prev.button;
          final busted = List.of(prev.busted);
          for (final (i, res) in s.recentHandResults.indexed) {
            hands++;
            if (!res.endedByFold) showdowns++;
            if (res.pots.length > 1) sidePots++;
            if (res.pots.any((p) => p.winners.length > 1)) splitPots++;
            if (i > 0) {
              do {
                button = (button + 1) % seats;
              } while (busted[button]);
            }
            checkHandResult(res, seats, button);
            for (final b in res.bustedSeats) {
              busted[b] = true;
            }
          }
          if (s.recentHandResults.isNotEmpty) checkNewHand(prev, s);
          checkState(s, config);
          if (steps % 37 == 0) checkJsonAndViews(s);
        }
        expect(s.winner, isNotNull);
        expect(s.stacks[s.winner!], config.totalChips);
        expect(s.bustOrder.toSet().length, seats - 1);
        expect(s.bustOrder.contains(s.winner), isFalse);
      }
      // The fuzz must actually reach the interesting cases.
      expect(showdowns, greaterThan(500));
      expect(sidePots, greaterThan(100));
      expect(splitPots, greaterThan(10));
      expect(hands, greaterThan(2000));
    });
  });
}

// ---------------------------------------------------------------------------
// Fuzz helpers

PokerMove pickMove(PokerLegalActions legal, PokerRng rng) {
  final x = rng.nextInt(100);
  final r = legal.raise;
  if (x < 12 && legal.canFold) return const FoldMove();
  if (x < 20 && legal.canAllIn) return const AllInMove();
  if (x < 40 && r != null) {
    return r.moveTo(r.min + rng.nextInt(r.max - r.min + 1));
  }
  if (x < 48 && r != null) return r.moveTo(r.min);
  if (x < 52 && legal.presets.isNotEmpty) {
    return legal.presets[rng.nextInt(legal.presets.length)].move;
  }
  if (legal.canCheck) return const CheckMove();
  if (legal.canCall) return const CallMove();
  return legal.moves.first;
}

/// Independent model of the betting rules (POKER-RULES.md section 3), built
/// only from the public action history of the current street.
void checkLegalAgainstModel(PokerState s, PokerLegalActions legal) {
  final n = s.config.seats;
  final seat = s.turn!;
  var bet = 0;
  var lastFull = s.bigBlind;
  final reopened = List.filled(n, true);
  for (final h in s.history.where((h) => h.street == s.phase)) {
    if (h.kind == PokerActionKind.smallBlind ||
        h.kind == PokerActionKind.bigBlind) {
      if (h.amountTo > bet) bet = h.amountTo;
      continue;
    }
    if (h.amountTo > bet) {
      final raise = h.amountTo - bet;
      if (raise >= lastFull) {
        lastFull = raise;
        for (var i = 0; i < n; i++) {
          reopened[i] = true;
        }
      }
      bet = h.amountTo;
    }
    reopened[h.seat] = false;
  }
  expect(s.currentBet, bet, reason: 'current bet');
  final stack = s.stacks[seat];
  final toCall = bet - s.committed[seat];
  final othersActive = [
    for (var i = 0; i < n; i++)
      if (i != seat && !s.folded[i] && !s.allIn[i]) i
  ].isNotEmpty;
  final canRaise = reopened[seat] && stack > toCall && othersActive;
  final allInTo = s.committed[seat] + stack;
  expect(legal.canFold, toCall > 0);
  expect(legal.canCheck, toCall <= 0);
  expect(legal.callAmount, toCall <= 0 ? 0 : (toCall < stack ? toCall : stack));
  expect(legal.allInTo, allInTo);
  expect(legal.canAllIn, stack <= toCall || canRaise);
  if (!canRaise) {
    expect(legal.raise, isNull, reason: 'seat $seat may not raise: $legal');
    expect(legal.presets, isEmpty);
    return;
  }
  final r = legal.raise!;
  expect(r.kind, bet == 0 ? RaiseKind.bet : RaiseKind.raise);
  final minTo = bet == 0 ? s.bigBlind : bet + lastFull;
  expect(r.min, minTo < allInTo ? minTo : allInTo, reason: 'min raise');
  expect(r.max, allInTo);
  expect(legal.presets.map((p) => p.kind), RaisePresetKind.values);
  for (final p in legal.presets) {
    expect(r.contains(p.amountTo), isTrue, reason: '${p.kind} unclamped');
    expect(legal.allows(p.move), isTrue);
  }
  expect(legal.presets.last.amountTo, allInTo);
}

void checkState(PokerState s, PokerConfig config) {
  final n = config.seats;
  expect(PokerEngine.totalChips(s), config.totalChips, reason: 'chips');
  for (var i = 0; i < n; i++) {
    expect(s.stacks[i], greaterThanOrEqualTo(0));
    expect(s.committed[i], lessThanOrEqualTo(s.totalCommitted[i]));
    if (s.busted[i]) {
      expect(s.stacks[i] + s.totalCommitted[i], 0);
      if (s.phase == PokerPhase.matchEnd) continue;
      expect(s.folded[i], isTrue);
      expect(s.holeCards[i], isEmpty);
    }
    if (s.allIn[i] && s.phase != PokerPhase.matchEnd) {
      expect(s.stacks[i], 0);
    }
  }
  expect(s.handNumber, greaterThanOrEqualTo(1));
  final lvl = config.levelForHand(s.handNumber);
  expect([s.smallBlind, s.bigBlind], [lvl.small, lvl.big]);
  if (s.phase == PokerPhase.matchEnd) {
    expect(s.turn, isNull);
    return;
  }
  expect(
      [PokerPhase.preflop, PokerPhase.flop, PokerPhase.turn, PokerPhase.river],
      contains(s.phase));
  expect(
      s.board.length,
      {
            PokerPhase.preflop: 0,
            PokerPhase.flop: 3,
            PokerPhase.turn: 4
          }[s.phase] ??
          5);
  final t = s.turn!;
  expect(s.folded[t] || s.allIn[t] || s.busted[t], isFalse);
  expect(s.stacks[t], greaterThan(0));
  expect(s.busted[s.button], isFalse);
  // Every card appears exactly once among holes, board and deck.
  final all = [for (final h in s.holeCards) ...h, ...s.board, ...s.deck];
  final burns = {
        PokerPhase.preflop: 0,
        PokerPhase.flop: 1,
        PokerPhase.turn: 2
      }[s.phase] ??
      3;
  expect(all.toSet().length, all.length);
  expect(all.length, 52 - burns);
  final live = s.liveSeats;
  for (final i in live) {
    expect(s.holeCards[i], hasLength(2));
  }
  // Blinds sit next to the button (heads-up: the button is the small blind).
  int next(int from) {
    for (var k = 1; k <= n; k++) {
      if (!s.busted[(from + k) % n]) return (from + k) % n;
    }
    throw StateError('none');
  }

  if (live.length == 2) {
    expect(s.smallBlindSeat, s.button);
  } else {
    expect(s.smallBlindSeat, next(s.button));
  }
  expect(s.bigBlindSeat, next(s.smallBlindSeat));
}

/// Checks the hand just finished against an independent payout.
void checkHandResult(PokerHandResult res, int n, int button) {
  final c = res.contributed;
  final total = sum(c);
  expect(sum(res.payouts), total, reason: 'payouts == pot');
  expect(res.totalPot, total);
  // No uncalled chips stay in: the biggest contribution is matched.
  final sorted = [...c]..sort();
  expect(sorted[n - 1], sorted[n - 2], reason: 'uncalled chips kept: $c');
  for (var i = 0; i < n; i++) {
    expect(res.stacksAfter[i], greaterThanOrEqualTo(0));
  }
  // Players out this hand: fewer chips at the start of the hand first (a
  // busted seat started with exactly what it put in); ties clockwise from
  // the button.
  for (final b in res.bustedSeats) {
    expect(res.stacksAfter[b], 0);
  }
  expect(res.bustedSeats.toSet(), {
    for (var i = 0; i < n; i++)
      if (res.stacksAfter[i] == 0 && c[i] > 0) i
  });
  for (var k = 1; k < res.bustedSeats.length; k++) {
    final a = res.bustedSeats[k - 1], b = res.bustedSeats[k];
    expect(
        c[a] < c[b] ||
            (c[a] == c[b] && (a - button - 1) % n < (b - button - 1) % n),
        isTrue,
        reason: 'bust order ${res.bustedSeats} for $c');
  }
  if (res.endedByFold) {
    expect(res.shown, isEmpty);
    expect(res.winners, hasLength(1));
    return;
  }
  expect(res.board, hasLength(5));
  final live = {for (final h in res.shown) h.seat};
  final value = {
    for (final h in res.shown)
      h.seat: evaluate7([...h.cards, ...res.board]).value
  };
  for (final h in res.shown) {
    expect(h.rank.value, value[h.seat]);
  }
  // You never win more from an opponent than you put in yourself.
  for (final w in live) {
    var cap = 0;
    for (var o = 0; o < n; o++) {
      cap += c[o] < c[w] ? c[o] : c[w];
    }
    expect(res.payouts[w], lessThanOrEqualTo(cap));
  }
  // The best hand at the table wins at least its share of the main pot.
  final best = value.values.reduce((a, b) => a > b ? a : b);
  for (final w in live.where((w) => value[w] == best)) {
    expect(res.payouts[w], greaterThan(0));
  }
  // Independent side-pot split (layers between live contributions; odd
  // chips clockwise from the button).
  final ref = List.filled(n, 0);
  final levels = {for (final s in live) c[s]}.toList()..sort();
  var prevLevel = 0;
  for (var k = 0; k < levels.length; k++) {
    final level = levels[k];
    var amount = 0;
    for (var o = 0; o < n; o++) {
      final top = k == levels.length - 1 ? c[o] : (c[o] < level ? c[o] : level);
      if (top > prevLevel) amount += top - prevLevel;
    }
    final elig = [
      for (final s in live)
        if (c[s] >= level) s
    ];
    final bestHere = elig.map((s) => value[s]!).reduce((a, b) => a > b ? a : b);
    final ws = [
      for (var i = 1; i <= n; i++)
        if (elig.contains((button + i) % n) &&
            value[(button + i) % n] == bestHere)
          (button + i) % n
    ];
    for (var i = 0; i < ws.length; i++) {
      ref[ws[i]] += amount ~/ ws.length + (i < amount % ws.length ? 1 : 0);
    }
    prevLevel = level;
  }
  expect(res.payouts, ref, reason: 'payouts for contributions $c');
}

/// Who acts next, from the public history only: the first seat clockwise
/// that is still in with chips and either owes chips or has not acted on
/// this street (when someone is left to bet against).
void checkTurnOrder(PokerState prev, int actor, PokerState s) {
  if (s.phase == PokerPhase.matchEnd) return;
  final n = s.config.seats;
  final acted = {
    for (final h in s.history)
      if (h.street == s.phase &&
          h.kind != PokerActionKind.smallBlind &&
          h.kind != PokerActionKind.bigBlind)
        h.seat
  };
  final active = [
    for (var i = 0; i < n; i++)
      if (!s.folded[i] && !s.allIn[i]) i
  ];
  bool needs(int i) =>
      active.contains(i) &&
      (s.committed[i] < s.currentBet ||
          (!acted.contains(i) && active.length >= 2));
  final sameStreet = s.handNumber == prev.handNumber &&
      s.phase == prev.phase &&
      s.recentHandResults.isEmpty;
  final from = sameStreet
      ? actor
      : (s.phase == PokerPhase.preflop ? s.bigBlindSeat : s.button);
  int? first;
  for (var k = 1; k <= n; k++) {
    if (needs((from + k) % n)) {
      first = (from + k) % n;
      break;
    }
  }
  expect(s.turn, first, reason: 'turn after seat $actor');
  if (!sameStreet && s.recentHandResults.isEmpty) {
    // The street that just ended had finished: everyone able to bet acted
    // and matched the biggest bet.
    final old = s.history.where((h) => h.street == prev.phase).toList();
    final last = <int, int>{};
    final voluntarily = <int>{};
    for (final h in old) {
      last[h.seat] = h.amountTo;
      if (h.kind != PokerActionKind.smallBlind &&
          h.kind != PokerActionKind.bigBlind) {
        voluntarily.add(h.seat);
      }
    }
    final top = [
      for (final e in last.entries)
        if (!s.folded[e.key]) e.value
    ].fold(0, (a, b) => a > b ? a : b);
    if (active.length >= 2) {
      for (final i in active) {
        expect(voluntarily.contains(i), isTrue,
            reason: 'street ended before seat $i acted');
        expect(last[i], top, reason: 'seat $i did not match');
      }
    } else if (active.length == 1) {
      expect(last[active.single] ?? 0, top,
          reason: 'seat ${active.single} never called');
    }
    // A new street: nobody has acted and the bet is 0.
    expect(acted, isEmpty);
    expect(s.currentBet, 0);
    expect(s.lastAggressor, isNull);
  }
}

void checkNewHand(PokerState prev, PokerState s) {
  if (s.phase == PokerPhase.matchEnd) return;
  if (s.recentHandResults.length != 1) return;
  final n = s.config.seats;
  expect(s.handNumber, prev.handNumber + 1);
  // The button moves to the next seat still in the match.
  var b = prev.button;
  do {
    b = (b + 1) % n;
  } while (s.busted[b]);
  expect(s.button, b, reason: 'button after ${prev.button}');
}

void checkJsonAndViews(PokerState s) {
  final text = jsonEncode(s.toJson());
  final back =
      PokerState.fromJson((jsonDecode(text) as Map).cast<String, Object?>());
  expect(jsonEncode(back.toJson()), text);
  final n = s.config.seats;
  for (var seat = -1; seat < n; seat++) {
    final v = PokerEngine.viewFor(s, seat);
    final j = v.toJson()
      ..remove('lastHandResult')
      ..remove('recentHandResults');
    final vt = jsonEncode(j);
    expect(vt.contains('matchSeed'), isFalse);
    final secret = <PokerCard>[
      for (var o = 0; o < n; o++)
        if (o != seat) ...s.holeCards[o],
      ...s.deck,
    ];
    for (final c in secret) {
      expect(vt.contains('"${c.code}"'), isFalse,
          reason: 'view for $seat leaks ${c.code}');
    }
    final vb = PokerSeatView.fromJson(
        (jsonDecode(jsonEncode(v.toJson())) as Map).cast<String, Object?>());
    expect(jsonEncode(vb.toJson()), jsonEncode(v.toJson()));
  }
}

// ---------------------------------------------------------------------------
// Directed scenarios

PokerHandResult playToEnd(PokerState s) {
  final hand = s.handNumber;
  while (s.handNumber == hand && s.phase != PokerPhase.matchEnd) {
    final l = PokerEngine.legalActions(s, s.turn!);
    s = act(s, s.turn!, l.canCheck ? const CheckMove() : const CallMove());
  }
  return s.lastHandResult!;
}

void directed() {
  group('side pots', () {
    test(
        'five all-ins: equal amounts split a side pot, a folded caller feeds '
        'three pots', () {
      // 6 seats, button 0: SB 1, BB 2, UTG 3.
      var s = rigged(
        seats: 6,
        button: 0,
        stacks: [1000, 100, 300, 300, 600, 1000],
        holes: ['8S 8H', 'AS AH', 'QS QH', 'QD QC', 'TS TH', '3S 4H'],
        board: '2C 7D 9H JS KD',
      );
      expect(s.turn, 3);
      s = act(s, 3, const AllInMove()); // 300
      s = act(s, 4, const AllInMove()); // 600, a full raise
      s = act(s, 5, const CallMove()); // 600, 400 behind
      s = act(s, 0, const CallMove()); // 600, 400 behind
      s = act(s, 1, const AllInMove()); // 100: a call for less
      s = act(s, 2, const AllInMove()); // 300: a call for less
      expect(s.phase, PokerPhase.flop);
      expect(s.turn, 5, reason: 'first live seat left of the button');
      expect(s.pots.map((p) => p.amount), [600, 1000, 900]);
      expect(
          s.pots.map((p) => p.eligible),
          [
            [1, 2, 3, 4, 5, 0],
            [2, 3, 4, 5, 0],
            [4, 5, 0]
          ].map((l) => l..sort()));
      s = act(s, 5, const BetMove(200));
      s = act(s, 0, const FoldMove()); // 600 stays in, seat 0 can't win it
      final r = s.lastHandResult!;
      expect(r.contributed, [600, 100, 300, 300, 600, 600],
          reason: 'the uncalled 200 went back');
      expect(r.pots.map((p) => p.amount), [600, 1000, 900]);
      expect(r.pots[0].winners, [1]);
      expect(r.pots[1].winners, [2, 3]);
      expect(r.pots[1].shares, [500, 500]);
      expect(r.pots[2].winners, [4]);
      expect(r.pots[2].eligible, [4, 5]);
      expect(r.payouts, [0, 600, 500, 500, 900, 0]);
      expect(r.stacksAfter, [400, 600, 500, 500, 900, 400]);
      expect(r.shown.map((h) => h.seat).toSet(), {1, 2, 3, 4, 5});
      expect(r.bustedSeats, isEmpty);
    });

    test('all-ins on different streets, short all-in on the turn', () {
      // 3 seats, button 0 first preflop; SB 1, BB 2.
      var s = rigged(
        seats: 3,
        button: 0,
        stacks: [1000, 400, 1000],
        holes: ['KS KH', 'AS AH', 'QS QH'],
        board: '2C 7D 9H 3S 4D',
      );
      s = act(s, 0, const RaiseMove(100));
      s = act(s, 1, const CallMove());
      s = act(s, 2, const CallMove());
      expect(s.turn, 1);
      s = act(s, 1, const AllInMove()); // flop: bet 300 all-in
      s = act(s, 2, const CallMove());
      s = act(s, 0, const CallMove());
      expect(s.phase, PokerPhase.turn);
      expect(s.turn, 2);
      s = act(s, 2, const BetMove(500));
      s = act(s, 0, const AllInMove()); // 600: a raise of 100, short
      final l = PokerEngine.legalActions(s, 2);
      expect(l.raise, isNull, reason: 'short all-in does not reopen');
      expect(l.callAmount, 100);
      s = act(s, 2, const CallMove());
      final r = s.lastHandResult!;
      expect(r.contributed, [1000, 400, 1000]);
      expect(r.pots.map((p) => p.amount), [1200, 1200]);
      expect(r.payouts, [1200, 1200, 0]);
      expect(r.board, hasLength(5));
      expect(r.bustedSeats, [2]);
      expect(s.bustOrder, [2]);
    });
  });

  group('odd chips', () {
    test('three-way split wraps round the button', () {
      // 4 seats, button 2: SB 3, BB 0, UTG 1. The board is a royal flush.
      var s = rigged(
        seats: 4,
        button: 2,
        holes: ['2C 3D', '2D 3C', '4H 5H', '2H 3H'],
        board: 'AS KS QS JS TS',
      );
      expect([s.smallBlindSeat, s.bigBlindSeat, s.turn], [3, 0, 1]);
      s = act(s, 1, const CallMove());
      s = act(s, 2, const CallMove());
      s = act(s, 3, const CallMove());
      s = act(s, 0, const CheckMove());
      expect(s.turn, 3);
      s = act(s, 3, const CheckMove());
      s = act(s, 0, const BetMove(20));
      s = act(s, 1, const CallMove());
      s = act(s, 2, const FoldMove());
      s = act(s, 3, const CallMove());
      final r = playToEnd(s);
      expect(r.pots.single.amount, 140);
      expect(r.pots.single.winners, [3, 0, 1]);
      expect(r.pots.single.shares, [47, 47, 46]);
      expect(r.payouts, [47, 46, 0, 47]);
      expect(r.pots.single.handDescription, 'Royal flush');
    });

    test('odd chips are settled pot by pot', () {
      // 3 seats, button 0; seat 1 is short. Seats 1 and 2 tie and seat 0
      // folds after putting chips in both pots.
      var s = rigged(
        seats: 3,
        button: 0,
        stacks: [1000, 25, 1000],
        holes: ['7C 2D', 'AS KD', 'AH KC'],
        board: 'QS JD 4C 3H 9S',
      );
      s = act(s, 0, const RaiseMove(41));
      s = act(s, 1, const AllInMove()); // 25
      s = act(s, 2, const RaiseMove(82)); // full raise of 41
      s = act(s, 0, const CallMove());
      // Flop: 2 bets, 0 folds.
      expect(s.turn, 2);
      s = act(s, 2, const BetMove(20));
      s = act(s, 0, const FoldMove());
      final r = s.lastHandResult!;
      // Main pot 75 (25 x 3) split 1/2: 38 to seat 1 (left of the button).
      // Side pot 2 x 57 = 114 only seat 2 can win.
      expect(r.pots.map((p) => p.amount), [75, 114]);
      expect(r.pots[0].shares, [38, 37]);
      expect(r.payouts, [0, 38, 151]);
    });
  });

  group('uncalled bets', () {
    test('an uncalled river bet goes back; the rest is won', () {
      var s = rigged(seats: 2, button: 0);
      s = act(s, 0, const CallMove());
      s = act(s, 1, const CheckMove());
      for (var i = 0; i < 4; i++) {
        s = act(s, s.turn!, const CheckMove());
      }
      expect(s.phase, PokerPhase.river);
      s = act(s, 1, const BetMove(300));
      s = act(s, 0, const FoldMove());
      final r = s.lastHandResult!;
      expect(r.contributed, [20, 20]);
      expect(r.payouts, [0, 40]);
      expect(r.stacksAfter, [980, 1020]);
    });

    test('a raise called only by a shorter all-in: the excess comes back', () {
      var s = rigged(
        seats: 3,
        button: 0,
        stacks: [1000, 1000, 150],
        holes: ['AS AH', '7C 2D', 'KS KH'],
        board: '2C 7D 9H JS 4D',
      );
      s = act(s, 0, const RaiseMove(500));
      s = act(s, 1, const FoldMove());
      s = act(s, 2, const AllInMove()); // 150
      final r = s.lastHandResult!;
      expect(r.contributed, [150, 10, 150]);
      expect(r.payouts, [310, 0, 0]);
      expect(r.stacksAfter, [1160, 990, 0]);
    });
  });

  group('heads-up and the button', () {
    test(
        'the table shrinks to two: the button posts the small blind and acts '
        'first preflop, last after', () {
      // 3 seats, button 0: SB 1 (short), BB 2.
      var s = rigged(
        seats: 3,
        button: 0,
        stacks: [1000, 50, 1000],
        holes: ['AS AH', '7C 2D', '8C 3D'],
        board: 'KC QD 6H 5S 3H',
      );
      s = act(s, 0, const RaiseMove(200));
      s = act(s, 1, const AllInMove());
      s = act(s, 2, const FoldMove());
      expect(s.handNumber, 2);
      expect(s.bustOrder, [1]);
      expect(s.button, 2, reason: 'next seat still in after 0');
      expect(s.smallBlindSeat, 2);
      expect(s.bigBlindSeat, 0);
      expect(s.committed, [20, 0, 10]);
      expect(s.turn, 2, reason: 'heads-up: the button acts first preflop');
      s = act(s, 2, const CallMove());
      expect(s.turn, 0, reason: 'big blind option');
      s = act(s, 0, const CheckMove());
      expect(s.turn, 0, reason: 'heads-up: the big blind acts first after');
      s = act(s, 0, const CheckMove());
      expect(s.turn, 2);
      // Hand 3: the button moves to seat 0.
      s = act(s, 2, const BetMove(20));
      s = act(s, 0, const FoldMove());
      expect(
          [s.button, s.smallBlindSeat, s.bigBlindSeat, s.turn], [0, 0, 2, 0]);
    });

    test(
        'both blinds bust: the button moves to the next seat still in; '
        'fewer chips at the start places lower', () {
      // 5 seats, button 0: SB 1 (100), BB 2 (60), UTG 3.
      var s = rigged(
        seats: 5,
        button: 0,
        stacks: [1000, 100, 60, 1000, 1000],
        holes: ['AS AH', '7C 2D', '8C 3D', '9C 4D', 'TC 5D'],
        board: 'KC QD 6H 5S 3H',
      );
      s = act(s, 3, const FoldMove());
      s = act(s, 4, const FoldMove());
      s = act(s, 0, const RaiseMove(200));
      s = act(s, 1, const AllInMove());
      s = act(s, 2, const AllInMove());
      final r = s.lastHandResult!;
      expect(r.contributed, [100, 100, 60, 0, 0]);
      expect(r.bustedSeats, [2, 1]);
      expect(s.bustOrder, [2, 1]);
      expect(s.button, 3);
      expect([s.smallBlindSeat, s.bigBlindSeat], [4, 0]);
      expect(s.turn, 3, reason: 'three left: the button is first preflop');
      expect(s.holeCards[1], isEmpty);
      expect(s.holeCards[2], isEmpty);
    });

    test(
        'two players bust with equal stacks: the one nearer the button\'s '
        'left is placed lower', () {
      var s = rigged(
        seats: 4,
        button: 0,
        stacks: [1000, 100, 100, 1000],
        holes: ['AS AH', '7C 2D', '8C 3D', '9C 4D'],
        board: 'KC QD 6H 5S 3H',
      );
      s = act(s, 3, const FoldMove());
      s = act(s, 0, const RaiseMove(200));
      s = act(s, 1, const AllInMove());
      s = act(s, 2, const AllInMove());
      expect(s.lastHandResult!.bustedSeats, [1, 2]);
    });

    test('the button itself busts: next hand it moves to the next seat in', () {
      var s = rigged(
        seats: 4,
        button: 1,
        stacks: [1000, 300, 1000, 1000],
        holes: ['AS AH', '7C 2D', '8C 3D', '9C 4D'],
        board: 'KC QD 6H 5S 3H',
      );
      // Button 1, SB 2, BB 3, UTG 0.
      s = act(s, 0, const RaiseMove(300));
      s = act(s, 1, const AllInMove());
      s = act(s, 2, const FoldMove());
      s = act(s, 3, const FoldMove());
      expect(s.bustOrder, [1]);
      expect(
          [s.button, s.smallBlindSeat, s.bigBlindSeat, s.turn], [2, 3, 0, 2]);
    });

    test(
        'the button busts at three-handed: no dead button, so the big blind '
        'posts again (documented)', () {
      // 3 seats, button 0 (300 chips), SB 1, BB 2.
      var s = rigged(
        seats: 3,
        button: 0,
        stacks: [300, 1000, 1000],
        holes: ['7C 2D', 'AS AH', '8C 3D'],
        board: 'KC QD 6H 5S 3H',
      );
      s = act(s, 0, const AllInMove());
      s = act(s, 1, const CallMove());
      s = act(s, 2, const FoldMove());
      expect(s.bustOrder, [0]);
      expect([s.button, s.smallBlindSeat, s.bigBlindSeat], [1, 1, 2]);
    });

    test('seven to ten seats: the button travels all the way round', () {
      for (final n in [7, 8, 9, 10]) {
        var s = rigged(seats: n, button: 0);
        for (var h = 0; h < n + 1; h++) {
          final b = h % n;
          expect(s.button, b);
          expect(s.smallBlindSeat, (b + 1) % n);
          expect(s.bigBlindSeat, (b + 2) % n);
          expect(s.turn, (b + 3) % n, reason: 'UTG is left of the big blind');
          final hand = s.handNumber;
          while (s.handNumber == hand) {
            s = act(s, s.turn!, const FoldMove());
          }
        }
        expect(s.handNumber, n + 2);
      }
    });
  });

  group('short blinds', () {
    test('a big blind too short to cover: match the biggest blind posted', () {
      // 3 seats, button 0: SB 1 posts 10, BB 2 has only 5.
      var s = rigged(
        seats: 3,
        button: 0,
        stacks: [1000, 1000, 5],
        holes: ['KS KH', 'QS QH', 'AS AH'],
        board: '2C 7D 9H JS 4D',
      );
      expect(s.committed, [0, 10, 5]);
      expect(s.allIn[2], isTrue);
      expect(s.currentBet, 10);
      var l = PokerEngine.legalActions(s, 0);
      expect(l.callAmount, 10);
      expect(l.raise!.min, 30, reason: 'a raise is still at least a big blind');
      s = act(s, 0, const CallMove());
      l = PokerEngine.legalActions(s, 1);
      expect(s.turn, 1);
      expect(l.canCheck, isTrue, reason: 'the small blind has the option');
      s = act(s, 1, const CheckMove());
      expect(s.phase, PokerPhase.flop);
      expect(s.pots.map((p) => p.amount), [15, 10]);
      final r = playToEnd(s);
      expect(r.payouts, [10, 0, 15]);
    });

    test(
        'small blind alone against a short all-in big blind: no decision, '
        'the extra 5 comes back', () {
      var s = rigged(
        seats: 3,
        button: 0,
        stacks: [1000, 1000, 5],
        holes: ['KS KH', 'QS QH', 'AS AH'],
        board: '2C 7D 9H JS 4D',
      );
      s = act(s, 0, const FoldMove());
      final r = s.lastHandResult!;
      expect(r.handNumber, 1);
      expect(r.contributed, [0, 5, 5]);
      expect(r.payouts, [0, 0, 10]);
      expect(r.stacksAfter, [1000, 995, 10]);
    });

    test('heads-up, big blind all-in for less than a big blind: call or fold',
        () {
      final d = PokerEngine.newMatch(
          matchSeed: 3, config: const PokerConfig(seats: 2, startingStack: 15));
      // Hand 1: blinds 10/20, stacks 15: the big blind is all-in for 15 and
      // the small blind must decide whether to call 5 more.
      expect(d.currentBet, 15);
      expect(d.turn, d.smallBlindSeat);
      expect(PokerEngine.legalActions(d, d.turn!).raise, isNull);
    });
  });

  group('reopening and the minimum raise', () {
    test('POKER-RULES.md example: Ann, Ben, Cara, Dev', () {
      // 6 seats, button 0: SB 1, BB 2. Ann 3, Ben 4, Cara 5 (150), Dev 0.
      var s = rigged(
          seats: 6, button: 0, stacks: [1000, 1000, 1000, 1000, 1000, 150]);
      s = act(s, 3, const RaiseMove(100));
      s = act(s, 4, const CallMove());
      s = act(s, 5, const AllInMove());
      expect(s.currentBet, 150);
      var l = PokerEngine.legalActions(s, 0);
      expect(l.raise!.min, 230);
      s = act(s, 0, const CallMove());
      s = act(s, 1, const FoldMove());
      // BB has not acted: may raise; a full raise reopens it for everyone.
      l = PokerEngine.legalActions(s, 2);
      expect(l.raise!.min, 230);
      s = act(s, 2, const CallMove());
      for (final seat in [3, 4]) {
        l = PokerEngine.legalActions(s, seat);
        expect(l.raise, isNull, reason: 'seat $seat already acted');
        expect(l.canAllIn, isFalse);
        expect(l.callAmount, 50);
        s = act(s, seat, const CallMove());
      }
      expect(s.phase, PokerPhase.flop);
    });

    test('a full raise after a short all-in reopens, and sets the new minimum',
        () {
      var s = rigged(
          seats: 6, button: 0, stacks: [1000, 1000, 1000, 1000, 1000, 150]);
      s = act(s, 3, const RaiseMove(100)); // +80
      s = act(s, 4, const CallMove());
      s = act(s, 5, const AllInMove()); // 150, short
      s = act(s, 0, const RaiseMove(300)); // +150, full
      expect(s.minRaiseTo, 450);
      s = act(s, 1, const FoldMove());
      s = act(s, 2, const FoldMove());
      final l = PokerEngine.legalActions(s, 3);
      expect(l.raise, isNotNull);
      expect(l.raise!.min, 450);
    });

    test('preflop short all-in over the big blind: blinds still have options',
        () {
      // 4 seats, button 0: SB 1, BB 2, UTG 3 has 30.
      var s = rigged(seats: 4, button: 0, stacks: [1000, 1000, 1000, 30]);
      s = act(s, 3, const AllInMove()); // 30: a raise of 10, short
      expect(s.minRaiseTo, 50);
      var l = PokerEngine.legalActions(s, 0);
      expect(l.raise!.min, 50);
      s = act(s, 0, const CallMove());
      s = act(s, 1, const CallMove());
      l = PokerEngine.legalActions(s, 2);
      expect(l.raise!.min, 50, reason: 'the big blind has not acted');
      s = act(s, 2, const RaiseMove(50));
      l = PokerEngine.legalActions(s, 0);
      expect(l.raise!.min, 70, reason: 'BB made a full raise (+20)');
    });

    test('postflop all-in bet smaller than the big blind', () {
      // 3 seats, button 0; seat 2 will have 15 left on the flop.
      var s = rigged(seats: 3, button: 0, stacks: [1000, 1000, 35]);
      s = act(s, 0, const CallMove());
      s = act(s, 1, const CallMove());
      s = act(s, 2, const CheckMove());
      expect(s.turn, 1);
      s = act(s, 1, const CheckMove());
      s = act(s, 2, const AllInMove()); // bets 15 < big blind
      expect(s.history.last.kind, PokerActionKind.bet);
      final l0 = PokerEngine.legalActions(s, 0);
      expect(l0.raise!.kind, RaiseKind.raise);
      expect(l0.raise!.min, 35, reason: '15 + a full bet of 20');
      expect(l0.presets.every((p) => p.amountTo >= 35), isTrue);
      s = act(s, 0, const CallMove());
      final l1 = PokerEngine.legalActions(s, 1);
      expect(l1.raise, isNull, reason: 'seat 1 checked; no full bet since');
      expect(l1.callAmount, 15);
    });
  });

  group('board run-out', () {
    test('everyone all-in preflop: board dealt with burns, showdown', () {
      var s = rigged(
        seats: 4,
        button: 0,
        holes: ['AS AH', 'KS KH', 'QS QH', 'JS JH'],
        board: '2C 7D 9H 3S 4D',
      );
      final deck = s.deck;
      s = act(s, 3, const AllInMove());
      s = act(s, 0, const AllInMove());
      s = act(s, 1, const AllInMove());
      expect(s.phase, PokerPhase.preflop, reason: 'BB still to act');
      expect(s.handNumber, 1);
      s = act(s, 2, const AllInMove());
      final r = s.lastHandResult!;
      expect(r.board, [deck[1], deck[2], deck[3], deck[5], deck[7]]);
      expect(r.payouts, [4000, 0, 0, 0]);
      expect(s.phase, PokerPhase.matchEnd);
      expect(s.winner, 0);
      expect(s.bustOrder, [1, 2, 3],
          reason: 'equal stacks: left of button '
              'first');
      expect(r.shown.first.seat, 3,
          reason: 'UTG made the last raise... '
              'unless later all-ins raised');
    });

    test('dealing starts left of the button, one card at a time', () {
      for (final n in [2, 6, 10]) {
        final s0 = rigged(seats: n, button: n - 1);
        final deck = pokerShuffledDeck(s0.matchSeed, 1);
        for (var i = 0; i < n; i++) {
          expect(s0.holeCards[i], [deck[i], deck[n + i]]);
        }
      }
    });
  });

  group('blind levels and the hand counter', () {
    test('levels follow the hand number, double past the table', () {
      const c = PokerConfig(
          seats: 2,
          levels: [BlindLevel(5, 10), BlindLevel(10, 20)],
          handsPerLevel: 2);
      expect([
        for (var h = 1; h <= 8; h++) c.levelForHand(h).toString()
      ], [
        '5/10',
        '5/10',
        '10/20',
        '10/20',
        '20/40',
        '20/40',
        '40/80',
        '40/80'
      ]);
      for (var i = 1; i < 40; i++) {
        expect(c.level(i + 1).big, c.level(i).big * 2);
        expect(c.level(i + 1).small, c.level(i).small * 2);
      }
      expect(c.level(80), c.level(41), reason: 'doubling stops (no overflow)');
      var s = PokerEngine.newMatch(matchSeed: 1, config: c);
      for (var h = 1; h <= 5; h++) {
        expect(s.handNumber, h);
        expect([s.smallBlind, s.bigBlind],
            [c.levelForHand(h).small, c.levelForHand(h).big]);
        final v = PokerEngine.viewFor(s, 0);
        expect(v.levelIndex, (h - 1) ~/ 2);
        expect(v.handsLeftAtLevel, 2 - (h - 1) % 2);
        s = act(s, s.turn!, const FoldMove());
      }
    });

    test('hands that play themselves still count', () {
      // Both stacks smaller than the big blind after hand 1.
      const c = PokerConfig(
          seats: 3, startingStack: 20, levels: [BlindLevel(10, 20)]);
      var s = PokerEngine.newMatch(matchSeed: 5, config: c);
      var last = s.handNumber;
      while (s.phase != PokerPhase.matchEnd) {
        final l = PokerEngine.legalActions(s, s.turn!);
        s = act(s, s.turn!, l.canCall ? const CallMove() : const CheckMove());
        final nums = s.recentHandResults.map((r) => r.handNumber).toList();
        for (var i = 0; i < nums.length; i++) {
          expect(nums[i], last + i);
        }
        if (nums.isNotEmpty) last = nums.last + 1;
      }
      expect(s.lastHandResult!.handNumber, s.handNumber);
    });
  });

  group('evaluator edge cases', () {
    int v(String c) => evaluate7(pokerCards(c)).value;
    String d(String c) => evaluate7(pokerCards(c)).describe();
    test('wheel and steel wheel', () {
      expect(d('AS 2D 3C 4H 5S 9D KC'), 'Straight, 5 high');
      expect(d('AS 2S 3S 4S 5S 9D KC'), 'Straight flush, 5 high');
      expect(v('AS 2D 3C 4H 5S 6D KC'), greaterThan(v('AS 2D 3C 4H 5S 9D KC')));
      expect(d('AS 2D 3C 4H 5S 6D KC'), 'Straight, 6 high');
      expect(d('QS KD AC 2H 3S 8D 9C'), 'High card, Ace',
          reason: 'no wrap-round');
      expect(v('AS 2S 3S 4S 5S 6H 7H'), greaterThan(v('AS KS QS 9S 8S 6H 7H')));
      expect(d('AS KS QS JS TS 9S 8S'), 'Royal flush');
      expect(d('9S KS QS JS TS 8S 2D'), 'Straight flush, King high');
    });
    test('flush beats straight, full house beats flush', () {
      expect(d('2H 5H 7H 9H JH TD 8C'), 'Flush, Jack high');
      expect(d('2H 2D 2C 9H JH 9D 8H'), 'Full house, 2s full of 9s');
      expect(d('6H 7H 8D 9H TC 2H 3H'), 'Flush, 9 high',
          reason: 'flush ranks over the straight');
    });
    test('kickers', () {
      expect(v('AS AD KC 8H 5S 3D 2C'), greaterThan(v('AS AD QC JH TS 3D 2C')));
      expect(v('KS KD 9C 9H AS 3D 2C'), greaterThan(v('KS KD 9C 9H QS 3D 2C')));
      expect(v('7S 7D 7C AH 2S 3D 4C') > v('7S 7D 7C KH QS 3D 5C'), isTrue);
      // Six-card flush: best five only.
      expect(v('AH KH 9H 7H 5H 3H 2D'), v('AH KH 9H 7H 5H 4H 2D'));
      // Quads on board: the kicker plays, a second pair does not matter.
      expect(v('9S 9D 9C 9H AS 2D 2C'), v('9S 9D 9C 9H AC 3D 4C'));
    });
    test('counterfeited two pair', () {
      // Board K K Q Q 5: 3-3 is counterfeited; A-2 wins on the kicker.
      const board = 'KS KD QC QH 5S';
      expect(v('3C 3D $board'), lessThan(v('AC 2D $board')));
      expect(d('3C 3D $board'), 'Two pair, Kings and Queens');
      // A 6-high straight on board counterfeits A-2's wheel.
      expect(d('AS 2D 3C 4H 5S 6D 9C'), 'Straight, 6 high');
      // Board straight: a single higher card makes a better straight.
      expect(v('7C 2D 3S 4H 5D 6C KH'), greaterThan(v('AC 2D 3S 4H 5D 6C KH')));
    });
  });

  test('handValueOf2Plus agrees with handValueOfIds', () {
    final rng = PokerRng(99);
    for (var i = 0; i < 20000; i++) {
      final deck = List.generate(52, (i) => i);
      for (var k = 0; k < 7; k++) {
        final j = k + rng.nextInt(52 - k);
        final t = deck[k];
        deck[k] = deck[j];
        deck[j] = t;
      }
      final board = deck.sublist(2, 7);
      for (final bc in [3, 4, 5]) {
        expect(handValueOf2Plus(deck[0], deck[1], board, bc),
            handValueOfIds([deck[0], deck[1], ...board.take(bc)], bc + 2));
      }
    }
  });

  group('JSON and views', () {
    test('legal actions round-trip; old states without recent results load',
        () {
      var s = rigged(seats: 10, button: 4);
      final l = PokerEngine.legalActions(s, s.turn!);
      final back = PokerLegalActions.fromJson(
          (jsonDecode(jsonEncode(l.toJson())) as Map).cast<String, Object?>());
      expect(jsonEncode(back.toJson()), jsonEncode(l.toJson()));
      expect(back.moves, l.moves);
      final j = s.toJson()..remove('recentHandResults');
      final old = PokerState.fromJson(
          (jsonDecode(jsonEncode(j)) as Map).cast<String, Object?>());
      expect(old.recentHandResults, isEmpty);
      expect(() => PokerState.fromJson({...s.toJson(), 'format': 99}),
          throwsFormatException);
      s = act(s, s.turn!, const FoldMove());
      expect(
          PokerEngine.apply(s,
              const PokerAction(seat: 0, move: FoldMove(), expectedVersion: 0)),
          isA<PokerRejected>());
    });

    test('showdown shows only the players still in; folds show nothing', () {
      var s = rigged(
        seats: 3,
        button: 0,
        holes: ['AS AH', '7C 2D', 'KS KH'],
        board: '2C 7D 9H JS 4D',
      );
      s = act(s, 0, const RaiseMove(60));
      s = act(s, 1, const FoldMove());
      s = act(s, 2, const CallMove());
      final r = playToEnd(s);
      expect(r.shown.map((h) => h.seat), [2, 0],
          reason: 'everyone checked the river: left of the button first');
      for (var seat = -1; seat < 3; seat++) {
        final text = jsonEncode(PokerEngine.viewFor(s, seat).toJson());
        expect(
            text.contains('"7C"') &&
                seat != 1 &&
                !r.board.contains(PokerCard.parse('7C')),
            isFalse);
      }
      expect(PokerEngine.viewFor(s, -1).myHoleCards, isEmpty);
      expect(PokerEngine.viewFor(s, -1).legal.isEmpty, isTrue);
    });
  });

  group('presets', () {
    test('a stack below the minimum raise: every preset is the all-in', () {
      var s = rigged(seats: 3, button: 0, stacks: [1000, 1000, 1000]);
      s = act(s, 0, const RaiseMove(500));
      s = act(s, 1, const RaiseMove(990)); // all but 10... a full raise
      final l = PokerEngine.legalActions(s, 2);
      expect(l.raise!.min, 1000);
      expect(l.raise!.max, 1000);
      expect(l.presets.map((p) => p.amountTo).toSet(), {1000});
      expect(l.moves, [
        const FoldMove(),
        const CallMove(),
        const RaiseMove(1000),
        const AllInMove()
      ]);
    });

    test(
        'half pot below the minimum bet is raised to it; pot above the '
        'stack is cut to all-in', () {
      var s = rigged(seats: 2, button: 0, stacks: [1000, 150]);
      s = act(s, 0, const CallMove());
      s = act(s, 1, const CheckMove());
      // Pot 40; BB first postflop with 130.
      var l = PokerEngine.legalActions(s, 1);
      expect(l.presets.map((p) => p.amountTo), [20, 30, 40, 130]);
      s = act(s, 1, const BetMove(100));
      l = PokerEngine.legalActions(s, 0);
      // Raise min 200; seat 1 has only 30 behind but is not all-in, so
      // raising is still allowed.
      expect(l.raise!.min, 200);
      // Pot 140, 100 to call: half pot = 100 + 240 / 2.
      expect(l.presets.map((p) => p.amountTo), [220, 280, 340, 980]);
    });

    test(
        'a bet that would exceed every opponent is still capped only by '
        'the stack (the excess comes back)', () {
      var s = rigged(seats: 2, button: 0, stacks: [1000, 150]);
      s = act(s, 0, const RaiseMove(980));
      expect(s.allIn[0], isFalse);
      s = act(s, 1, const FoldMove());
      expect(s.lastHandResult!.contributed, [20, 20]);
    });
  });

  group('ten seats', () {
    test('ten all-ins of different sizes make nine pots and a refund', () {
      final stacks = [100, 200, 300, 400, 500, 600, 700, 800, 900, 1000];
      final holes = [
        'AS AH',
        'KS KH',
        'QS QH',
        'JS JH',
        'TS TH',
        '9S 9H',
        '8S 8H',
        '7S 7H',
        '6S 6H',
        '5S 5H'
      ];
      var s = rigged(
          seats: 10,
          button: 9,
          stacks: stacks,
          holes: holes,
          board: '2C 3D 4C QD KC');
      expect([s.smallBlindSeat, s.bigBlindSeat, s.turn], [0, 1, 2]);
      while (s.handNumber == 1) {
        s = act(s, s.turn!, const AllInMove());
      }
      final r = s.lastHandResult!;
      // Seat 9's last 100 was matched by nobody: it comes back.
      expect(r.contributed, [...stacks.sublist(0, 9), 900]);
      expect(r.pots.map((p) => p.amount),
          [1000, 900, 800, 700, 600, 500, 400, 300, 200]);
      expect(
          r.pots.map((p) => p.eligible.length), [10, 9, 8, 7, 6, 5, 4, 3, 2]);
      // Kings (a set) win the two pots seat 1 is in; then each pot goes to
      // the best hand still eligible: set of queens, then the pairs.
      expect(r.pots.map((p) => p.winners.single), [1, 1, 2, 3, 4, 5, 6, 7, 8]);
      expect(r.payouts, [0, 1900, 800, 700, 600, 500, 400, 300, 200, 0]);
      expect(r.stacksAfter.last, 100);
      expect(r.bustedSeats, [0]);
      expect(s.button, 1, reason: 'seat 0 is out');
      expect([s.smallBlindSeat, s.bigBlindSeat, s.turn], [2, 3, 4]);
    });
  });
}
