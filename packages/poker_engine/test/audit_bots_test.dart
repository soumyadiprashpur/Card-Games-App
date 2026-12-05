// Spot checks for the bots: hand-built situations where a decent human
// player would call one answer clearly right (or clearly wrong). Each spot
// is decided many times with different random sources, so mixed strategies
// are checked by frequency.
import 'package:poker_engine/poker_engine.dart';
import 'package:poker_engine/src/bot_support.dart';
import 'package:poker_engine/src/hand_class.dart';
import 'package:test/test.dart';

import 'helpers.dart';

const hard = HardPokerBot();
const easy = EasyPokerBot();

/// A rigged first hand: [holes] gives hole cards for some seats (the rest
/// are dealt from the unused cards), [board] the five board cards (or
/// random ones), [stacks] the starting stacks (default 1000 each).
PokerState spot({
  required int seats,
  required int button,
  Map<int, String> holes = const {},
  String? board,
  List<int>? stacks,
}) {
  final used = <PokerCard>{
    for (final h in holes.values) ...pokerCards(h),
    if (board != null) ...pokerCards(board),
  };
  final rest = PokerCard.fullDeck.where((c) => !used.contains(c)).toList();
  var k = 0;
  final all = [
    for (var i = 0; i < seats; i++)
      holes[i] ?? '${rest[k++].code} ${rest[k++].code}',
  ];
  return rigged(
    seats: seats,
    button: button,
    holes: all,
    board: board,
    stacks: stacks ?? List.filled(seats, 1000),
  );
}

/// Applies moves in order for whoever is on turn.
PokerState play(PokerState s, List<PokerMove> moves) {
  for (final m in moves) {
    s = act(s, s.turn!, m);
  }
  return s;
}

/// Folds every seat until [seat] is on turn.
PokerState foldTo(PokerState s, int seat) {
  while (s.turn != seat) {
    s = act(s, s.turn!, const FoldMove());
  }
  return s;
}

/// How often [bot] picks each kind of move in [s] over [n] random sources.
Map<String, int> dist(PokerState s, PokerBot bot, {int n = 100}) {
  final view = PokerEngine.viewFor(s, s.turn!);
  final out = <String, int>{};
  for (var i = 0; i < n; i++) {
    final m = bot.choose(view, view.legal, PokerRng(1000 + i * 7919));
    expect(view.legal.allows(m), isTrue, reason: 'illegal $m');
    out.update(m.type, (c) => c + 1, ifAbsent: () => 1);
  }
  return out;
}

int count(Map<String, int> d, List<String> kinds) =>
    kinds.fold(0, (a, k) => a + (d[k] ?? 0));

const aggressive = ['bet', 'raise', 'allIn'];
const continuing = ['call', 'bet', 'raise', 'allIn'];

/// Every one of the 169 starting-hand classes as two cards.
List<String> allClasses() {
  const r = '23456789TJQKA';
  final out = <String>[];
  for (var a = 12; a >= 0; a--) {
    for (var b = a; b >= 0; b--) {
      if (a == b) {
        out.add('${r[a]}S ${r[b]}H');
      } else {
        out.add('${r[a]}S ${r[b]}S');
        out.add('${r[a]}S ${r[b]}H');
      }
    }
  }
  return out;
}

double pctOf(String h) {
  final c = pokerCards(h);
  return preflopPct(c[0].id, c[1].id);
}

/// A bot wrapper that runs [check] on every decision.
class CheckedBot extends PokerBot {
  const CheckedBot(this.inner, this.check);
  final PokerBot inner;
  final void Function(PokerSeatView v, PokerLegalActions l, PokerMove m) check;
  @override
  PokerMove choose(PokerSeatView v, PokerLegalActions l, PokerRng rng) {
    final m = inner.choose(v, l, rng);
    check(v, l, m);
    return m;
  }
}

void main() {
  group('never folds when it can check', () {
    for (final (name, bot) in [('Hard', hard), ('Easy', easy)]) {
      for (final seats in [2, 6, 10]) {
        test('$name, $seats seats', () {
          var decisions = 0;
          final checked = CheckedBot(bot, (v, l, m) {
            decisions++;
            if (l.canCheck) {
              expect(m, isNot(isA<FoldMove>()),
                  reason: 'folded with a free check: ${v.myHoleCards} '
                      '${v.board} ${v.phase}');
            }
          });
          for (var seed = 1; seed <= 8; seed++) {
            final bots = List<PokerBot>.generate(
                seats, (i) => i.isEven ? checked : const TagPokerBot());
            playOutPoker(
                PokerEngine.newMatch(
                    matchSeed: seed, config: PokerConfig(seats: seats)),
                bots);
          }
          expect(decisions, greaterThan(100));
        });
      }
    }
  });

  group('Hard preflop', () {
    test('never open-limps; folds trash under the gun at 10 seats', () {
      // 10 seats, button 0: UTG is seat 3.
      for (final h in allClasses()) {
        final s = spot(seats: 10, button: 0, holes: {3: h});
        expect(s.turn, 3);
        final d = dist(s, hard, n: 4);
        expect(d['call'] ?? 0, 0, reason: '$h open-limped: $d');
        if (pctOf(h) > 0.2) {
          expect(d['fold'], 4, reason: '$h (${pctOf(h)}) opened UTG: $d');
        }
      }
    });

    test('opening ranges widen with position and narrow with players', () {
      double openRate(int seats, int seat, {int button = 0}) {
        var opens = 0, n = 0;
        for (final h in allClasses()) {
          var s = spot(seats: seats, button: button, holes: {seat: h});
          s = foldTo(s, seat);
          final d = dist(s, hard, n: 1);
          final combos = h[0] == h[3] ? 6 : (h[1] == h[4] ? 4 : 12);
          n += combos;
          opens += count(d, aggressive) * combos;
        }
        return opens / n;
      }

      final utg10 = openRate(10, 3);
      final btn10 = openRate(10, 0);
      final utg6 = openRate(6, 3);
      final btn6 = openRate(6, 0);
      final huSb = openRate(2, 0);
      print('open rates: UTG10 ${(100 * utg10).round()}% '
          'BTN10 ${(100 * btn10).round()}% UTG6 ${(100 * utg6).round()}% '
          'BTN6 ${(100 * btn6).round()}% HU-SB ${(100 * huSb).round()}%');
      expect(utg10, inInclusiveRange(0.06, 0.16));
      expect(utg6, inInclusiveRange(0.12, 0.24));
      expect(btn6, inInclusiveRange(0.30, 0.60));
      expect(btn10, inInclusiveRange(0.30, 0.60));
      expect(huSb, inInclusiveRange(0.60, 0.95));
    });

    test('heads-up big blind defends a min-raise wide', () {
      var defend = 0, n = 0;
      for (final h in allClasses()) {
        var s = spot(seats: 2, button: 0, holes: {1: h});
        s = act(s, 0, const RaiseMove(40));
        final d = dist(s, hard, n: 1);
        final combos = h[0] == h[3] ? 6 : (h[1] == h[4] ? 4 : 12);
        n += combos;
        defend += count(d, continuing) * combos;
      }
      print('HU BB defends ${(100 * defend / n).round()}% vs a min-raise');
      expect(defend / n, greaterThan(0.6));
    });

    test('never folds aces or kings preflop, whatever the action', () {
      for (final hole in ['AS AH', 'KS KH']) {
        for (final seats in [2, 6, 10]) {
          // Facing an open, a 3-bet and an all-in.
          final scenarios = <PokerState Function()>[
            () {
              final s = spot(seats: seats, button: 0, holes: {
                seats == 2 ? 1 : 2: hole,
              });
              return play(s, [
                const RaiseMove(60),
                ...List.filled(seats - 2, const FoldMove()),
              ]);
            },
            () {
              final s = spot(seats: seats, button: 0, holes: {
                seats == 2 ? 1 : 2: hole,
              });
              return play(s, [
                const AllInMove(),
                ...List.filled(seats - 2, const FoldMove()),
              ]);
            },
          ];
          for (final make in scenarios) {
            final s = make();
            final d = dist(s, hard, n: 20);
            expect(d['fold'] ?? 0, 0,
                reason: '$hole at $seats seats folded: $d');
          }
        }
        // We open, the big blind 3-bets, then 4-bets all-in.
        var s = spot(seats: 6, button: 0, holes: {3: hole});
        s = play(s, [const RaiseMove(50)]);
        s = foldTo(s, 2);
        s = act(s, 2, const RaiseMove(160));
        expect(s.turn, 3);
        expect(dist(s, hard, n: 20)['fold'] ?? 0, 0, reason: '$hole vs 3-bet');
      }
    });

    test('short-stacked first in: shoves good hands, folds trash', () {
      // 8 big blinds on the button, folded round.
      for (final (h, shove) in [
        ('AS 9H', true),
        ('KS TS', true),
        ('6S 6H', true),
        ('7C 2D', false),
        ('9S 3H', false),
      ]) {
        var s = spot(
            seats: 6,
            button: 0,
            holes: {0: h},
            stacks: [160, 1000, 1000, 1000, 1000, 1000]);
        s = foldTo(s, 0);
        final d = dist(s, hard, n: 20);
        if (shove) {
          expect(d['allIn'], 20, reason: '$h: $d');
        } else {
          expect(d['fold'], 20, reason: '$h: $d');
        }
      }
      // Under the gun at 10 seats with 8 big blinds: tighter.
      for (final (h, shove) in [('AS JH', true), ('9S 5H', false)]) {
        final s = spot(
            seats: 10,
            button: 0,
            holes: {3: h},
            stacks: [1000, 1000, 1000, 160, ...List.filled(6, 1000)]);
        final d = dist(s, hard, n: 20);
        expect(d[shove ? 'allIn' : 'fold'], 20, reason: '$h UTG: $d');
      }
    });

    test('calls short shoves wide in the big blind, folds trash to big ones',
        () {
      // Button shoves 10 big blinds, small blind folds.
      for (final (h, call) in [
        ('AS 7H', true),
        ('KS 9H', true),
        ('8S 8H', true),
        ('7C 2D', false),
        ('9S 4H', false),
      ]) {
        var s = spot(
            seats: 6,
            button: 0,
            holes: {2: h},
            stacks: [200, 1000, 1000, 1000, 1000, 1000]);
        s = foldTo(s, 0);
        s = play(s, [const AllInMove(), const FoldMove()]);
        expect(s.turn, 2);
        final d = dist(s, hard, n: 20);
        expect(count(d, continuing) >= 15, call, reason: '$h vs 10bb: $d');
      }
    });

    test('calls a tiny all-in with any two cards (huge pot odds)', () {
      // Under the gun is all-in for 1.2 big blinds; the big blind needs 4
      // chips to win 48.
      for (final seats in [6, 10]) {
        final stacks = List.filled(seats, 1000);
        stacks[3] = 24;
        var s =
            spot(seats: seats, button: 0, holes: {2: '7C 2D'}, stacks: stacks);
        s = act(s, 3, const AllInMove());
        s = foldTo(s, 2);
        final d = dist(s, hard, n: 20);
        expect(count(d, continuing), 20, reason: '$seats seats: $d');
      }
    });

    test('deep behind a tiny all-in: raises aces to isolate, does not shove',
        () {
      final stacks = List.filled(6, 2000);
      stacks[3] = 24;
      var s = spot(seats: 6, button: 0, holes: {0: 'AS AH'}, stacks: stacks);
      s = act(s, 3, const AllInMove());
      s = foldTo(s, 0);
      final d = dist(s, hard, n: 20);
      expect(d['raise'], 20, reason: '$d');
    });

    test(
        'short (8bb) big blind against an open: shoves or folds strong '
        'hands, never flat-calls them', () {
      for (final h in ['AS 5H', 'KS 9S', '7S 7H', 'AS KH', 'QS TH']) {
        var s = spot(
            seats: 6,
            button: 0,
            holes: {2: h},
            stacks: [1000, 1000, 160, 1000, 1000, 1000]);
        s = foldTo(s, 0);
        s = play(s, [const RaiseMove(44), const FoldMove()]);
        final d = dist(s, hard, n: 20);
        expect(d['allIn'] ?? 0, greaterThanOrEqualTo(15), reason: '$h: $d');
      }
    });

    test(
        'with about 15bb, a 3-bet is an all-in, never a raise that commits '
        'the stack and can still fold', () {
      for (final h in allClasses()) {
        var s = spot(
            seats: 6,
            button: 0,
            holes: {2: h},
            stacks: [1000, 1000, 300, 1000, 1000, 1000]);
        s = foldTo(s, 0);
        s = play(s, [const RaiseMove(50), const FoldMove()]);
        final view = PokerEngine.viewFor(s, 2);
        for (var i = 0; i < 3; i++) {
          final m = hard.choose(view, view.legal, PokerRng(i));
          if (m case RaiseMove(:final amountTo)) {
            expect(amountTo, lessThan(0.4 * 300), reason: '$h: $m');
          }
        }
      }
    });

    test('folds trash to a big raise that is not all-in', () {
      // Blind against blind with 15bb: the small blind raises to about 6bb,
      // a third of the big blind's stack. Calling with 9-5 offsuit and
      // playing the rest out of position is a leak; so is shoving it.
      for (final h in ['9S 5H', '8S 3D', 'JC 2H']) {
        var s = spot(
            seats: 6,
            button: 0,
            holes: {2: h},
            stacks: [1000, 300, 300, 1000, 1000, 1000]);
        s = foldTo(s, 1);
        s = act(s, 1, const RaiseMove(123));
        expect(s.turn, 2);
        expect(dist(s, hard, n: 20)['fold'], 20, reason: h);
      }
    });
  });

  test('equity against a tight range that raised every street is low', () {
    // KK on an ace-high board against a 4-bet range that raised the flop,
    // turn and river: mostly aces or better. A failed sample must not fall
    // back to a random hand.
    final h = pokerCards('KS KC');
    final b = [for (final c in pokerCards('AS 7D 2C 9H 4S')) c.id];
    final eq = equityVsRanges(
      h1: h[0].id,
      h2: h[1].id,
      board: b,
      ranges: const [PreRange(0.065)],
      acts: const [
        [StreetAct.raise, StreetAct.raise, StreetAct.raise]
      ],
      iterations: 2000,
      rng: PokerRng(3),
    );
    expect(eq, lessThan(0.3));
  });

  group('Hard postflop', () {
    /// Heads-up hand that has reached the river with checks; seat 1 (big
    /// blind) acts first after the flop.
    PokerState huRiver(String hero, String villain, String board,
        {int heroSeat = 1}) {
      var s = spot(
          seats: 2,
          button: 0,
          holes: {heroSeat: hero, 1 - heroSeat: villain},
          board: board);
      s = play(s, [const CallMove(), const CheckMove()]);
      while (s.phase != PokerPhase.river) {
        s = act(s, s.turn!, const CheckMove());
      }
      return s;
    }

    test('bets the nuts on the river when checked to (2, 6, 10 seats)', () {
      // Heads-up, in position after a check.
      var s = huRiver('AS KS', '7C 2D', 'QS JS TS 4H 3D', heroSeat: 0);
      s = act(s, 1, const CheckMove());
      expect(count(dist(s, hard), aggressive), 100);

      for (final seats in [6, 10]) {
        // Three-way limped pot, hero (big blind, seat 2) acts first postflop
        // ... after the small blind checks.
        var s = spot(
            seats: seats,
            button: 0,
            holes: {2: 'AH 5H'},
            board: 'KH 9H 4H 2C 7S');
        s = foldTo(s, 0);
        s = play(s, [const CallMove(), const CallMove(), const CheckMove()]);
        while (s.phase != PokerPhase.river) {
          s = act(s, s.turn!, const CheckMove());
        }
        s = act(s, 1, const CheckMove());
        expect(s.turn, 2);
        final d = dist(s, hard);
        expect(count(d, aggressive), greaterThanOrEqualTo(95),
            reason: '$seats seats: $d');
      }
    });

    test('raises the nuts facing a river bet, never folds it', () {
      var s = huRiver('AS KS', '7C 2D', 'QS JS TS 4H 3D', heroSeat: 0);
      s = act(s, 1, const BetMove(30));
      final d = dist(s, hard);
      expect(d['fold'] ?? 0, 0);
      expect(count(d, aggressive), greaterThanOrEqualTo(90), reason: '$d');
      // Facing an all-in: calls.
      var s2 = huRiver('AS KS', '7C 2D', 'QS JS TS 4H 3D', heroSeat: 0);
      s2 = act(s2, 1, const AllInMove());
      expect(count(dist(s2, hard), continuing), 100);
    });

    test('never folds a near-nut hand on the flop or turn', () {
      // Top set on a dry flop facing a pot-sized bet, heads-up and 6-way.
      var s = spot(
          seats: 2, button: 0, holes: {0: 'KS KH'}, board: 'KD 7C 2S 9H 4D');
      s = play(s, [const RaiseMove(60), const CallMove()]);
      s = act(s, 1, const BetMove(120));
      final d = dist(s, hard);
      expect(d['fold'] ?? 0, 0, reason: '$d');
      // Nut flush on the turn facing a raise.
      var t = spot(
          seats: 6, button: 0, holes: {0: 'AH 8H'}, board: 'KH 9H 3C 2H 5S');
      t = foldTo(t, 0);
      t = play(t, [const RaiseMove(60), const FoldMove(), const CallMove()]);
      t = play(t, [const CheckMove(), const BetMove(60), const CallMove()]);
      expect(t.phase, PokerPhase.turn);
      t = act(t, 2, const BetMove(150));
      t = act(t, 0, const RaiseMove(450));
      t = act(t, 2, const AllInMove());
      expect(t.turn, 0);
      expect(dist(t, hard)['fold'] ?? 0, 0);
    });

    test('calls an all-in with an overpair only at the right price', () {
      // Flop Q-high dry board; villain shoves a small stack (great price).
      var s = spot(
          seats: 2,
          button: 0,
          holes: {0: 'AS AH'},
          board: 'QD 7C 2S 9H 4D',
          stacks: [1000, 300]);
      s = play(s, [const RaiseMove(60), const CallMove()]);
      s = act(s, 1, const AllInMove());
      expect(count(dist(s, hard), continuing), 100);

      // River: 4-flush, 4-straight board; villain (tight preflop 3-bettor)
      // bet every street and now shoves. Aces without a heart: fold.
      var r = spot(
          seats: 6,
          button: 0,
          holes: {0: 'AS AC'},
          board: '8H 9H TH 2C 7H',
          stacks: List.filled(6, 3000));
      r = foldTo(r, 0);
      r = play(
          r, [const RaiseMove(60), const FoldMove(), const RaiseMove(240)]);
      r = act(r, 0, const CallMove());
      r = act(r, 2, const BetMove(300)); // flop
      r = act(r, 0, const CallMove());
      r = act(r, 2, const BetMove(600)); // turn
      r = act(r, 0, const CallMove());
      r = act(r, 2, const AllInMove()); // river: 1,860 into 2,300 ... big
      expect(r.turn, 0);
      final d = dist(r, hard);
      expect(d['fold'] ?? 0, greaterThanOrEqualTo(80), reason: '$d');
    });

    test('does not pay off a huge river overbet with bottom pair', () {
      var s = spot(
          seats: 2,
          button: 0,
          holes: {0: '3S 2C'},
          board: 'KH QH 9H 4C 2S',
          stacks: [3000, 3000]);
      s = play(s, [const CallMove(), const CheckMove()]);
      while (s.phase != PokerPhase.river) {
        s = act(s, s.turn!, const CheckMove());
      }
      s = act(s, 1, const AllInMove());
      final d = dist(s, hard);
      expect(d['fold'], 100, reason: '$d');
    });

    test('bets are never tiny: at least a third of the pot', () {
      var bets = 0;
      final checked = CheckedBot(hard, (v, l, m) {
        if (v.phase == PokerPhase.preflop) return;
        final r = l.raise;
        if (r == null) return;
        final to = switch (m) {
          BetMove(:final amountTo) => amountTo,
          RaiseMove(:final amountTo) => amountTo,
          _ => null,
        };
        if (to == null || to == r.min) return;
        bets++;
        final added = to - v.currentBet;
        // The bet (or raise increment) against the pot after calling.
        final potAfterCall = v.potTotal + v.toCall;
        expect(added, greaterThanOrEqualTo(potAfterCall / 3 - 1),
            reason: 'tiny bet $m into ${v.potTotal}');
      });
      for (final seats in [2, 6, 10]) {
        for (var seed = 1; seed <= 6; seed++) {
          final bots = List<PokerBot>.generate(
              seats, (i) => i == 0 ? checked : const EasyPokerBot());
          playOutPoker(
              PokerEngine.newMatch(
                  matchSeed: seed, config: PokerConfig(seats: seats)),
              bots);
        }
      }
      expect(bets, greaterThan(50));
    });

    test(
        'bluffs the river with air at a moderate rate heads-up, '
        'hardly ever multiway', () {
      // Six-high with no pair, checked to in position on the river.
      var s = huRiver('6S 5S', 'KD 3C', 'AS 8S 3D JC TH', heroSeat: 0);
      s = act(s, 1, const CheckMove());
      final d = dist(s, hard, n: 400);
      final rate = count(d, aggressive) / 400;
      print('HU river bluff rate with air: ${(100 * rate).round()}%');
      expect(rate, inInclusiveRange(0.02, 0.35));

      var m = spot(
          seats: 6, button: 0, holes: {0: '6S 5S'}, board: 'AS 8S 3D JC TH');
      m = foldTo(m, 0);
      m = play(m, [const CallMove(), const CallMove(), const CheckMove()]);
      while (m.phase != PokerPhase.river || m.turn != 0) {
        m = act(m, m.turn!, const CheckMove());
      }
      final dm = dist(m, hard, n: 400);
      expect(count(dm, aggressive), lessThanOrEqualTo(12), reason: '$dm');
    });

    test('folds air to a big river bet', () {
      final s0 = huRiver('6S 5S', 'KD 3C', 'AS 8S 3D JC TH');
      final s = act(s0, 1, const CheckMove());
      final s2 = act(s, 0, const BetMove(40));
      expect(dist(s2, hard)['fold'], 100);
    });
  });

  group('Easy', () {
    test('never folds the nuts facing a bet', () {
      var s = spot(
          seats: 2,
          button: 0,
          holes: {0: 'AS KS', 1: '7C 2D'},
          board: 'QS JS TS 4H 3D');
      s = play(s, [const CallMove(), const CheckMove()]);
      for (final street in [PokerPhase.flop, PokerPhase.turn]) {
        expect(s.phase, street);
        s = play(s, [const CheckMove(), const CheckMove()]);
      }
      s = act(s, 1, const AllInMove());
      expect(dist(s, easy)['fold'] ?? 0, 0);
      // A set facing a pot-sized flop bet.
      var t = spot(
          seats: 6, button: 0, holes: {0: '7S 7H'}, board: '7D KC 2S 9H 4D');
      t = foldTo(t, 0);
      t = play(t, [const CallMove(), const FoldMove(), const CheckMove()]);
      t = act(t, 2, const BetMove(50));
      expect(t.turn, 0);
      expect(dist(t, easy)['fold'] ?? 0, 0);
    });

    test('does not shove trash, rarely shoves at all', () {
      var decisions = 0, shoves = 0;
      final checked = CheckedBot(easy, (v, l, m) {
        if (v.phase != PokerPhase.preflop || !l.canFold) return;
        decisions++;
        final stackBB = (v.stacks[v.seat] + v.committed[v.seat]) / v.bigBlind;
        if (m is AllInMove) {
          shoves++;
          final h = v.myHoleCards;
          if (stackBB > 15) {
            expect(preflopPct(h[0].id, h[1].id), lessThan(0.2),
                reason: 'Easy shoved $h with ${stackBB}bb');
          }
        }
      });
      for (final seats in [2, 6, 10]) {
        for (var seed = 1; seed <= 6; seed++) {
          final bots = List<PokerBot>.generate(
              seats, (i) => i == 0 ? checked : const TagPokerBot());
          playOutPoker(
              PokerEngine.newMatch(
                  matchSeed: seed, config: PokerConfig(seats: seats)),
              bots);
        }
      }
      expect(shoves / decisions, lessThan(0.08), reason: '$shoves/$decisions');
    });

    // That it loses clearly to Hard is checked in bots_test.dart.
    test('is not absurd: beats a calling station heads-up', () {
      var easyWins = 0;
      for (var seed = 1; seed <= 40; seed++) {
        for (final easySeat in [0, 1]) {
          final bots = <PokerBot>[
            const CallingStationPokerBot(),
            const CallingStationPokerBot()
          ];
          bots[easySeat] = easy;
          final s = playOutPoker(
              PokerEngine.newMatch(
                  matchSeed: seed, config: const PokerConfig(seats: 2)),
              bots);
          if (s.winner == easySeat) easyWins++;
        }
      }
      // Measured about 75% over 600 matches.
      expect(easyWins, greaterThan(48), reason: 'Easy won $easyWins of 80');
    });
  });

  test('strength classes: board plays and kickers', () {
    // Sanity on the classifier the bots rely on.
    int tier(String h, String b) {
      final c = pokerCards(h), bd = [for (final x in pokerCards(b)) x.id];
      return classify(c[0].id, c[1].id, bd, bd.length).tier;
    }

    expect(tier('AS KS', 'QS JS TS'), 4);
    expect(tier('3S 2C', 'KH QH 9H 4C 2S'), 1);
    expect(tier('KS KH', 'KD 7C 2S'), 4);
    expect(tier('AS AH', 'QD 7C 2S'), 2);
  });
}
