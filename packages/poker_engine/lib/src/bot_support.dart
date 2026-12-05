/// Shared analysis for the poker bots (not exported).
library;

import 'dart:typed_data';

import 'engine.dart';
import 'evaluator.dart';
import 'hand_class.dart';
import 'moves.dart';
import 'rng.dart';
import 'state.dart';
import 'view.dart';

/// Made-hand strength from the player's point of view.
/// 0 nothing (or only the board), 1 weak pair, 2 top pair / overpair,
/// 3 two pair / trips using a hole card, 4 set, straight or better.
class Strength {
  const Strength(this.tier, this.draw);
  final int tier;

  /// 0 none, 1 gutshot, 2 flush draw or open-ended straight draw (3 both).
  final int draw;

  bool get strongDraw => draw >= 2;
}

/// Classifies hole cards [h1], [h2] (ids) on the first [count] (3–5) cards
/// of [board].
Strength classify(int h1, int h2, List<int> board, int count) {
  final v = handValueOf2Plus(h1, h2, board, count);
  final cat = v >> 20;
  final r1 = h1 >> 2, r2 = h2 >> 2;
  final boardCount = Int8List(13);
  var boardMask = 0, boardMax = 0;
  final suitCount = Int8List(4);
  for (var i = 0; i < count; i++) {
    final r = board[i] >> 2;
    boardCount[r]++;
    boardMask |= 1 << r;
    if (r > boardMax) boardMax = r;
    suitCount[board[i] & 3]++;
  }

  int tier;
  if (cat >= 4) {
    tier = (count == 5 && handValueOfIds(board, 5) == v) ? 0 : 4;
  } else if (r1 == r2) {
    if (boardCount[r1] >= 1) {
      tier = 4;
    } else {
      tier = r1 > boardMax ? 2 : 1;
    }
  } else {
    final m1 = boardCount[r1], m2 = boardCount[r2];
    if (m1 >= 2 || m2 >= 2) {
      tier = 3;
    } else if (m1 > 0 && m2 > 0) {
      tier = 3;
    } else if (m1 > 0 || m2 > 0) {
      final r = m1 > 0 ? r1 : r2;
      tier = r == boardMax ? 2 : 1;
    } else {
      tier = 0;
    }
  }

  var draw = 0;
  if (count < 5 && tier < 4) {
    // Flush draw: four of a suit including a hole card.
    final s1 = h1 & 3, s2 = h2 & 3;
    if (suitCount[s1] + 1 + (s2 == s1 ? 1 : 0) == 4 ||
        (s2 != s1 && suitCount[s2] + 1 == 4)) {
      draw = 2;
    }
    // Straight draws: count ranks that complete a straight using a hole card.
    final all = boardMask | (1 << r1) | (1 << r2);
    if (straightHighOfMask(all) < 0) {
      var outs = 0;
      for (var x = 0; x < 13; x++) {
        final bit = 1 << x;
        if (all & bit != 0) continue;
        if (straightHighOfMask(all | bit) >= 0 &&
            straightHighOfMask(boardMask | bit) < 0) {
          outs++;
        }
      }
      if (outs >= 2) {
        draw = draw == 2 ? 3 : 2;
      } else if (outs == 1 && draw == 0) {
        draw = 1;
      }
    }
  }
  return Strength(tier, draw);
}

/// Board texture: 0 dry … 2 very wet.
int wetness(List<int> board, int count) {
  final suits = Int8List(4);
  var mask = 0;
  for (var i = 0; i < count; i++) {
    suits[board[i] & 3]++;
    mask |= 1 << (board[i] >> 2);
  }
  var maxSuit = 0;
  for (final s in suits) {
    if (s > maxSuit) maxSuit = s;
  }
  var w = 0;
  if (maxSuit >= 2) w++;
  if (maxSuit >= 3) w++;
  // Three ranks inside any 5-rank window (the wheel window counts A as low).
  var connected = bitCount13((mask & 0xF) | ((mask >> 8) & 0x10)) >= 3;
  for (var low = 0; low <= 8 && !connected; low++) {
    if (bitCount13((mask >> low) & 0x1F) >= 3) connected = true;
  }
  if (connected) w++;
  return w > 2 ? 2 : w;
}

/// The preflop acting order of the seats dealt into this hand: from the
/// first seat after the big blind round to the big blind.
List<int> preflopOrder(PokerSeatView v) {
  final n = v.seats;
  final out = <int>[];
  for (var i = 1; i <= n; i++) {
    final s = (v.bigBlindSeat + i) % n;
    if (!v.busted[s]) out.add(s);
  }
  return out;
}

/// Opponents' street actions, as used to narrow their ranges.
enum StreetAct { none, check, call, bet, raise }

/// For each seat, its most aggressive action on each postflop street
/// (index 0 flop, 1 turn, 2 river).
List<List<StreetAct>> postflopActs(PokerSeatView v) {
  final out = List.generate(v.seats, (_) => List.filled(3, StreetAct.none));
  for (final h in v.history) {
    final si = switch (h.street) {
      PokerPhase.flop => 0,
      PokerPhase.turn => 1,
      PokerPhase.river => 2,
      _ => -1,
    };
    if (si < 0) continue;
    final a = switch (h.kind) {
      PokerActionKind.check => StreetAct.check,
      PokerActionKind.call => StreetAct.call,
      PokerActionKind.bet => StreetAct.bet,
      PokerActionKind.raise => StreetAct.raise,
      _ => StreetAct.none,
    };
    if (a.index > out[h.seat][si].index) out[h.seat][si] = a;
  }
  return out;
}

/// A preflop range: hands with percentile in `[lo, hi]`; hands better than
/// [topCut] are kept only with weight [topWeight] (players who just call
/// usually raise their best hands).
class PreRange {
  const PreRange(this.hi, {this.lo = 0, this.topCut = 0, this.topWeight = 1});
  final double lo, hi, topCut, topWeight;

  static const any = PreRange(1.0);

  double weight(double pct) {
    if (pct > hi + 1e-9 || pct < lo) return 0;
    if (pct <= topCut) return topWeight;
    return 1;
  }
}

/// Probability that a player with strength [st] took action [a].
double actLikelihood(StreetAct a, Strength st) {
  switch (a) {
    case StreetAct.none:
      return 1;
    case StreetAct.check:
      return st.tier >= 4 ? 0.4 : (st.tier == 3 ? 0.6 : 1.0);
    case StreetAct.call:
      if (st.tier >= 1 || st.draw >= 2) return 1;
      return st.draw == 1 ? 0.5 : 0.12;
    case StreetAct.bet:
      if (st.tier >= 2) return 1;
      if (st.tier == 1 || st.draw >= 2) return 0.6;
      return 0.25;
    case StreetAct.raise:
      if (st.tier >= 3) return 1;
      if (st.tier == 2) return 0.45;
      if (st.draw >= 2) return 0.4;
      return 0.08;
  }
}

/// Monte Carlo equity (win = 1, tie = share) of hole cards [h1], [h2] on
/// [board] against [ranges] (one per opponent), narrowed by each opponent's
/// postflop actions [acts] (same order).
double equityVsRanges({
  required int h1,
  required int h2,
  required List<int> board,
  required List<PreRange> ranges,
  required List<List<StreetAct>> acts,
  required int iterations,
  required PokerRng rng,
}) {
  final nOpp = ranges.length;
  if (nOpp == 0) return 1;
  final known = <int>{h1, h2, ...board};
  final base = Int32List(52 - known.length);
  var k = 0;
  for (var c = 0; c < 52; c++) {
    if (!known.contains(c)) base[k++] = c;
  }
  final work = Int32List(base.length);
  final fullBoard = Int32List(5);
  for (var i = 0; i < board.length; i++) {
    fullBoard[i] = board[i];
  }
  final oppCards = Int32List(nOpp * 2);
  final streetCounts = [3, 4, 5];
  var total = 0.0;

  for (var it = 0; it < iterations; it++) {
    work.setAll(0, base);
    var n = work.length;
    for (var o = 0; o < nOpp; o++) {
      final range = ranges[o];
      final act = acts[o];
      var ia = 0, ib = 1;
      // If no candidate is accepted (tight range, narrowed by actions), use
      // the most likely one seen rather than whatever was drawn last: a
      // random hand would make big bets from tight ranges look weak.
      var bestW = -1.0, bestA = 0, bestB = 1;
      var accepted = false;
      for (var tries = 0; tries < 60; tries++) {
        ia = rng.nextInt(n);
        ib = rng.nextInt(n - 1);
        if (ib >= ia) ib++;
        final a = work[ia], b = work[ib];
        var w = range.weight(preflopPct(a, b));
        if (w <= 0) continue;
        for (var si = 0; si < 3 && w > 0; si++) {
          if (act[si] == StreetAct.none || streetCounts[si] > board.length) {
            continue;
          }
          w *= actLikelihood(act[si], classify(a, b, board, streetCounts[si]));
        }
        if (w >= 1 || rng.nextDouble() < w) {
          accepted = true;
          break;
        }
        if (w > bestW) {
          bestW = w;
          bestA = ia;
          bestB = ib;
        }
      }
      if (!accepted && bestW >= 0) {
        ia = bestA;
        ib = bestB;
      }
      oppCards[o * 2] = work[ia];
      oppCards[o * 2 + 1] = work[ib];
      // Remove both (higher index first).
      final hiI = ia > ib ? ia : ib, loI = ia > ib ? ib : ia;
      work[hiI] = work[--n];
      work[loI] = work[--n];
    }
    for (var i = board.length; i < 5; i++) {
      final j = rng.nextInt(n);
      fullBoard[i] = work[j];
      work[j] = work[--n];
    }
    final mine = handValueOf2Plus(h1, h2, fullBoard, 5);
    var best = 0, ties = 0;
    for (var o = 0; o < nOpp; o++) {
      final val =
          handValueOf2Plus(oppCards[o * 2], oppCards[o * 2 + 1], fullBoard, 5);
      if (val > best) {
        best = val;
        ties = 0;
      }
      if (val == best) ties++;
    }
    if (mine > best) {
      total += 1;
    } else if (mine == best) {
      total += 1 / (ties + 1);
    }
  }
  return total / iterations;
}

// ---------------------------------------------------------------------------
// Helpers shared by the rule bots.

List<int> holeIds(PokerSeatView v) => [for (final c in v.myHoleCards) c.id];
List<int> boardIds(PokerSeatView v) => [for (final c in v.board) c.id];

PokerMove checkOrFold(PokerLegalActions l) =>
    l.canCheck ? const CheckMove() : const FoldMove();

PokerMove checkOrCall(PokerLegalActions l) {
  if (l.canCheck) return const CheckMove();
  if (l.canCall) return const CallMove();
  return l.canAllIn ? const AllInMove() : const FoldMove();
}

/// Bet or raise to [amountTo] (street total), clamped to the legal range.
/// Goes all-in when the amount is (nearly) the whole stack. Falls back to
/// check/call if raising is not allowed.
PokerMove betTo(PokerLegalActions l, int amountTo) {
  final r = l.raise;
  if (r == null) return checkOrCall(l);
  if (amountTo >= r.max * 0.85 || r.min == r.max) {
    return l.canAllIn ? const AllInMove() : r.moveTo(r.max);
  }
  return r.moveTo(amountTo);
}

/// All-in if allowed, otherwise check/call.
PokerMove allIn(PokerLegalActions l) =>
    l.canAllIn ? const AllInMove() : checkOrCall(l);
