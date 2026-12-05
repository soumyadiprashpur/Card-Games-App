import 'dart:math' as math;

import 'bot_support.dart';
import 'bots.dart';
import 'engine.dart';
import 'hand_class.dart';
import 'moves.dart';
import 'rng.dart';
import 'state.dart';
import 'view.dart';

/// A strong bot.
///
/// Preflop: position-aware opening, 3-bet and calling ranges that depend on
/// how many players are left to act and on the effective stack in big
/// blinds; push/fold when short (about 12 big blinds or less); calls
/// all-ins by equity against the shover's likely range.
///
/// Postflop: Monte Carlo equity against each opponent's estimated range
/// (from their preflop action, then narrowed street by street by how they
/// bet, called or checked), compared with pot odds (plus implied odds for
/// strong draws, and a margin against calling off a stack light); value
/// bets sized by board texture, with some bluffs and semi-bluffs heads-up.
class HardPokerBot extends PokerBot {
  const HardPokerBot({
    this.iterations = 500,
    this.openScale = 1.0,
    this.bluffScale = 0.6,
    this.callMargin = 0.04,
    this.valueScale = 1.2,
    this.raiseScale = 1.5,
    this.looseFactor = 1.3,
  });

  /// Monte Carlo samples per postflop decision.
  final int iterations;

  /// Scales the opening ranges.
  final double openScale;

  /// Scales the bluff frequencies.
  final double bluffScale;

  /// Extra equity required to call, beyond the pot odds.
  final double callMargin;

  /// Value-bet when equity >= valueScale / (opponents + 1).
  final double valueScale;

  /// Raise for value when equity >= raiseScale / (opponents + 1).
  final double raiseScale;

  /// How much wider than "standard" the bot assumes opponents' ranges are.
  final double looseFactor;

  @override
  PokerMove choose(PokerSeatView v, PokerLegalActions l, PokerRng rng) {
    final moves = l.moves;
    if (moves.length == 1) return moves.single;
    final h = holeIds(v);
    if (v.phase == PokerPhase.preflop) return _preflop(v, l, rng, h);
    return _postflop(v, l, rng, h);
  }

  // -------------------------------------------------------------------------
  // Ranges

  /// Share of hands to open-raise with [behind] players left to act.
  double openPct(int behind, bool headsUp) {
    if (headsUp) return 0.75;
    return switch (behind) {
          <= 1 => 0.48,
          2 => 0.42,
          3 => 0.28,
          4 => 0.21,
          5 => 0.16,
          6 => 0.14,
          7 => 0.12,
          _ => 0.10,
        } *
        openScale;
  }

  /// Share of hands to move all-in with (first in) at [effBB] big blinds.
  static double pushPct(int behind, double effBB, bool headsUp) {
    final base = headsUp
        ? 0.68
        : switch (behind) {
            <= 1 => 0.58,
            2 => 0.40,
            3 => 0.30,
            4 => 0.23,
            5 => 0.18,
            6 => 0.15,
            7 => 0.13,
            _ => 0.11,
          };
    return math.min(1.0, base * math.pow(10 / math.max(effBB, 1), 0.7));
  }

  /// Seats after [seat] in the preflop order (dealt in this hand).
  static int _seatsAfter(PokerSeatView v, List<int> order, int seat) =>
      order.length - 1 - order.indexOf(seat);

  /// The estimated preflop range of [opp] from its preflop actions.
  PreRange rangeOf(PokerSeatView v, int opp, List<int> order) {
    final headsUp = v.liveSeats.length == 2;
    var raises = 0;
    PreRange r = PreRange.any;
    for (final h in v.history) {
      if (h.street != PokerPhase.preflop) break;
      if (h.kind == PokerActionKind.raise) {
        raises++;
        if (h.seat != opp) continue;
        if (raises == 1) {
          final total = (v.stacks[opp] + v.totalCommitted[opp]) / v.bigBlind;
          final behind = _seatsAfter(v, order, opp);
          final p = h.allIn && total <= 15
              ? pushPct(behind, total, headsUp)
              : openPct(behind, headsUp);
          r = PreRange(math.min(1.0, p * looseFactor));
        } else if (raises == 2) {
          r = PreRange(0.10 * looseFactor);
        } else {
          r = PreRange(0.05 * looseFactor);
        }
      } else if (h.kind == PokerActionKind.call && h.seat == opp) {
        r = switch (raises) {
          0 => const PreRange(0.75, topCut: 0.05, topWeight: 0.3),
          1 => const PreRange(0.5, topCut: 0.03, topWeight: 0.3),
          2 => const PreRange(0.14, topCut: 0.02, topWeight: 0.4),
          _ => const PreRange(0.06),
        };
      }
    }
    return r;
  }

  // -------------------------------------------------------------------------
  // Preflop

  PokerMove _preflop(
      PokerSeatView v, PokerLegalActions l, PokerRng rng, List<int> h) {
    final me = v.seat;
    final bb = v.bigBlind;
    final pct = preflopPct(h[0], h[1]);
    final order = preflopOrder(v);
    final headsUp = v.liveSeats.length == 2;
    final myIdx = order.indexOf(me);
    var behind = 0;
    for (var i = myIdx + 1; i < order.length; i++) {
      if (!v.folded[order[i]] && !v.allIn[order[i]]) behind++;
    }
    var raises = 0, limpers = 0, callersAfterRaise = 0;
    PokerActionRecord? lastRaise;
    for (final r in v.history) {
      if (r.kind == PokerActionKind.raise) {
        raises++;
        lastRaise = r;
        callersAfterRaise = 0;
      } else if (r.kind == PokerActionKind.call) {
        if (raises == 0) {
          limpers++;
        } else {
          callersAfterRaise++;
        }
      }
    }
    final myTotal = v.stacks[me] + v.totalCommitted[me];
    var oppMax = 0;
    for (final o in v.inHand) {
      if (o == me) continue;
      oppMax = math.max(oppMax, v.stacks[o] + v.totalCommitted[o]);
    }
    final effBB = math.min(myTotal, oppMax) / bb;
    final toCall = v.toCall;
    final isSB = me == v.smallBlindSeat;

    if (raises == 0) {
      if (effBB <= 12) {
        final p = pushPct(behind, effBB, headsUp) * (limpers > 0 ? 0.6 : 1.0);
        if (pct <= p) return allIn(l);
        return checkOrFold(l);
      }
      final open = openPct(behind, headsUp);
      final base = effBB <= 20 ? 2.2 : (isSB && !headsUp ? 3.0 : 2.5);
      if (limpers == 0) {
        if (pct <= open) return betTo(l, (base * bb).round());
        if (l.canCheck) return const CheckMove();
        return const FoldMove();
      }
      if (pct <= open * 0.55) return betTo(l, ((4 + limpers) * bb).round());
      if (l.canCheck) return const CheckMove();
      if (pct <= 0.30 && behind <= 2) return const CallMove();
      if (isSB && pct <= 0.45) return const CallMove();
      return const FoldMove();
    }

    // Facing a raise.
    final raiser = lastRaise!.seat;
    if (toCall >= 0.33 * myTotal ||
        (lastRaise.allIn && toCall > 0.2 * myTotal) ||
        effBB <= 12) {
      return _allInDecision(v, l, rng, h, order, myTotal);
    }
    final ip = _postflopIndex(v, me) > _postflopIndex(v, raiser);
    if (raises == 1) {
      var rOpen = math.min(
          1.0, openPct(_seatsAfter(v, order, raiser), headsUp) * looseFactor);
      if (v.currentBet > (4 + limpers) * bb) rOpen *= 0.7;
      final threeBet = math.max(0.025, rOpen * 0.2);
      int threeBetSize() =>
          ((ip ? 3.0 : 3.7) * v.currentBet + callersAfterRaise * v.currentBet)
              .round();
      if (pct <= threeBet) return betTo(l, threeBetSize());
      if (pct <= threeBet + 0.10 &&
          (h[0] & 3) == (h[1] & 3) &&
          rng.nextDouble() < 0.2 * bluffScale) {
        return betTo(l, threeBetSize());
      }
      var callP = rOpen * (ip ? 0.7 : 0.45);
      if (me == v.bigBlindSeat && toCall <= 3 * bb) callP = rOpen * 0.9;
      if (toCall > 0.12 * myTotal) callP *= 0.6;
      if (pct <= callP) return const CallMove();
      return const FoldMove();
    }
    if (pct <= 0.022) {
      return myTotal / bb <= 60
          ? allIn(l)
          : betTo(l, (2.3 * v.currentBet).round());
    }
    if (pct <= 0.065 && toCall <= 0.2 * myTotal) return const CallMove();
    return const FoldMove();
  }

  /// Seat index in postflop acting order (higher acts later).
  static int _postflopIndex(PokerSeatView v, int seat) =>
      (seat - v.button - 1) % v.seats;

  /// Facing a big raise or an all-in preflop: call (or shove) only with
  /// enough equity against the likely ranges.
  PokerMove _allInDecision(PokerSeatView v, PokerLegalActions l, PokerRng rng,
      List<int> h, List<int> order, int myTotal) {
    final me = v.seat;
    final ranges = <PreRange>[];
    for (final o in v.inHand) {
      if (o == me || v.committed[o] <= v.bigBlind) continue;
      ranges.add(rangeOf(v, o, order));
    }
    if (ranges.isEmpty) return checkOrCall(l);
    final eq = equityVsRanges(
      h1: h[0],
      h2: h[1],
      board: const [],
      ranges: ranges,
      acts: List.generate(ranges.length,
          (_) => const [StreetAct.none, StreetAct.none, StreetAct.none]),
      iterations: 400,
      rng: rng,
    );
    final toCall = v.toCall;
    final potOdds = toCall / (v.potTotal + toCall);
    if (eq >= potOdds + 0.02) {
      if (l.canAllIn && eq > 1.25 / (ranges.length + 1) && l.raise != null) {
        return const AllInMove();
      }
      return checkOrCall(l);
    }
    return checkOrFold(l);
  }

  // -------------------------------------------------------------------------
  // Postflop

  PokerMove _postflop(
      PokerSeatView v, PokerLegalActions l, PokerRng rng, List<int> h) {
    final me = v.seat;
    final b = boardIds(v);
    final street = b.length - 3; // 0 flop, 1 turn, 2 river
    final pot = v.potTotal;
    final toCall = v.toCall;
    final myStack = v.stacks[me];
    final order = preflopOrder(v);
    final opps = [
      for (final o in v.inHand)
        if (o != me) o
    ];
    final nOpp = opps.length;
    final allActs = postflopActs(v);
    final eq = equityVsRanges(
      h1: h[0],
      h2: h[1],
      board: b,
      ranges: [for (final o in opps) rangeOf(v, o, order)],
      acts: [for (final o in opps) allActs[o]],
      iterations: iterations,
      rng: rng,
    );
    final st = classify(h[0], h[1], b, b.length);
    final wet = wetness(b, b.length);
    var oppStack = 0;
    for (final o in opps) {
      oppStack = math.max(oppStack, v.stacks[o]);
    }
    final effStack = math.min(myStack, oppStack);
    final bluffMul = bluffScale * (nOpp == 1 ? 1.0 : (nOpp == 2 ? 0.35 : 0.0));

    if (toCall <= 0) {
      final valueThr = valueScale / (nOpp + 1);
      if (eq >= valueThr) {
        if (eq > 0.9 && street == 0 && wet == 0 && rng.nextDouble() < 0.25) {
          return const CheckMove(); // occasional slow-play on dry flops
        }
        final frac = street == 2
            ? (eq > 0.85 ? 0.85 : 0.6)
            : (wet == 0 ? 0.45 : (wet == 1 ? 0.6 : 0.75));
        return betTo(l, (pot * frac).round());
      }
      var bp = 0.0;
      final wasPfr = _lastPreflopRaiser(v) == me;
      final betLast = street > 0 && _aggressorOn(v, street - 1) == me;
      switch (street) {
        case 0:
          bp = st.strongDraw
              ? 0.55
              : (st.draw == 1 ? 0.3 : (wasPfr ? 0.35 : 0.1));
        case 1:
          bp = st.strongDraw
              ? 0.4
              : (st.draw == 1 ? 0.15 : (betLast ? 0.2 : 0.06));
        default:
          bp = (st.tier == 0 && eq < 0.25) ? (betLast ? 0.2 : 0.1) : 0.0;
      }
      if (st.tier >= 1 && street == 2) bp = 0;
      if (rng.nextDouble() < bp * bluffMul) {
        final frac = street == 2 ? 0.6 : (wet == 0 ? 0.45 : 0.6);
        return betTo(l, (pot * frac).round());
      }
      return const CheckMove();
    }

    final potOdds = toCall / (pot + toCall);
    var need = potOdds + callMargin;
    if (st.strongDraw && street < 2 && effStack > 3 * pot) need -= 0.05;
    if (toCall > 0.5 * myStack) need += 0.04;
    final raiseThr = raiseScale / (nOpp + 1);
    if (eq >= raiseThr &&
        l.raise != null &&
        (street == 2 || rng.nextDouble() < 0.8)) {
      return betTo(l, v.currentBet + ((pot + toCall) * 0.8).round());
    }
    if (st.strongDraw &&
        street == 0 &&
        nOpp == 1 &&
        l.raise != null &&
        eq >= need - 0.1 &&
        rng.nextDouble() < 0.2 * bluffScale) {
      return betTo(l, (v.currentBet * 2.7).round());
    }
    if (eq >= need) return checkOrCall(l);
    return const FoldMove();
  }

  static int? _lastPreflopRaiser(PokerSeatView v) {
    int? r;
    for (final h in v.history) {
      if (h.street != PokerPhase.preflop) break;
      if (h.kind == PokerActionKind.raise) r = h.seat;
    }
    return r;
  }

  /// Last bettor/raiser on postflop street [streetIdx] (0 flop).
  static int? _aggressorOn(PokerSeatView v, int streetIdx) {
    final street =
        [PokerPhase.flop, PokerPhase.turn, PokerPhase.river][streetIdx];
    int? r;
    for (final h in v.history) {
      if (h.street == street && h.isAggressive) r = h.seat;
    }
    return r;
  }
}
