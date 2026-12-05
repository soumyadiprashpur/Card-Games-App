import 'bot_support.dart';
import 'engine.dart';
import 'hand_class.dart';
import 'moves.dart';
import 'rng.dart';
import 'state.dart';
import 'view.dart';

export 'hard_bot.dart' show HardPokerBot;

/// A bot decides from what its seat may know ([PokerSeatView]), the legal
/// moves and a seeded random source — never from the full state.
/// Implementations are const-constructible and hold no mutable state, so
/// they can be sent to `Isolate.run`.
abstract class PokerBot {
  const PokerBot();
  PokerMove choose(PokerSeatView view, PokerLegalActions legal, PokerRng rng);
}

// ---------------------------------------------------------------------------

/// Picks a random legal move. For simulation tests only.
class RandomPokerBot extends PokerBot {
  const RandomPokerBot();
  @override
  PokerMove choose(PokerSeatView view, PokerLegalActions legal, PokerRng rng) {
    final r = legal.raise;
    if (r != null && rng.nextInt(10) < 2) {
      return r.moveTo(r.min + rng.nextInt(r.max - r.min + 1));
    }
    final m = legal.moves;
    return m[rng.nextInt(m.length)];
  }
}

/// Never folds, never raises: checks or calls everything. A baseline for
/// measuring the other bots.
class CallingStationPokerBot extends PokerBot {
  const CallingStationPokerBot();
  @override
  PokerMove choose(PokerSeatView view, PokerLegalActions legal, PokerRng rng) =>
      checkOrCall(legal);
}

/// A simple tight-aggressive rule bot: plays the top ~18% of hands, raises
/// them, bets made hands and folds weak ones. A baseline for measuring.
class TagPokerBot extends PokerBot {
  const TagPokerBot();

  @override
  PokerMove choose(PokerSeatView v, PokerLegalActions l, PokerRng rng) {
    if (l.moves.length == 1) return l.moves.single;
    final h = holeIds(v);
    final bb = v.bigBlind;
    final me = v.seat;
    if (v.phase == PokerPhase.preflop) {
      final pct = preflopPct(h[0], h[1]);
      final stackBB = (v.stacks[me] + v.committed[me]) / bb;
      final raised = v.currentBet > bb;
      if (stackBB <= 12) {
        if (pct <= (raised ? 0.10 : 0.22)) {
          return l.canAllIn ? const AllInMove() : checkOrCall(l);
        }
        return checkOrFold(l);
      }
      if (!raised) {
        if (pct <= 0.18) return betTo(l, 3 * bb);
        return checkOrFold(l);
      }
      if (pct <= 0.04) return betTo(l, v.currentBet * 3);
      if (pct <= 0.10) return checkOrCall(l);
      return checkOrFold(l);
    }
    final b = boardIds(v);
    final st = classify(h[0], h[1], b, b.length);
    final pot = v.potTotal;
    if (v.toCall <= 0) {
      if (st.tier >= 2) return betTo(l, (pot * 0.66).round());
      if (st.strongDraw && rng.nextInt(2) == 0) {
        return betTo(l, (pot * 0.5).round());
      }
      return checkOrFold(l);
    }
    if (st.tier >= 3) return betTo(l, v.currentBet * 3);
    if (st.tier == 2) return checkOrCall(l);
    if (st.strongDraw && v.toCall <= pot * 0.5 && b.length < 5) {
      return checkOrCall(l);
    }
    return checkOrFold(l);
  }
}

/// Loose-passive: plays too many hands, calls too often, rarely raises,
/// makes the odd small bluff and folds trash to big bets. Beatable by a
/// sensible human.
class EasyPokerBot extends PokerBot {
  const EasyPokerBot();

  @override
  PokerMove choose(PokerSeatView v, PokerLegalActions l, PokerRng rng) {
    if (l.moves.length == 1) return l.moves.single;
    final h = holeIds(v);
    final bb = v.bigBlind;
    final me = v.seat;
    final stackTotal = v.stacks[me] + v.committed[me];
    final roll = rng.nextDouble();

    if (v.phase == PokerPhase.preflop) {
      final pct = preflopPct(h[0], h[1]);
      final raised = v.currentBet > bb;
      if (!raised) {
        if (pct <= 0.06 && roll < 0.5) return betTo(l, 3 * bb);
        if (pct <= 0.65 || l.canCheck) return checkOrCall(l);
        return checkOrFold(l);
      }
      final callFrac = v.toCall / stackTotal;
      if (pct <= 0.03 && roll < 0.4) {
        return betTo(l, (v.currentBet * 2.5).round());
      }
      if (pct <= 0.15) return checkOrCall(l);
      if (pct <= 0.45 && callFrac <= 0.12) return checkOrCall(l);
      if (pct <= 0.70 && v.toCall <= 2 * bb) return checkOrCall(l);
      return checkOrFold(l);
    }

    final b = boardIds(v);
    final st = classify(h[0], h[1], b, b.length);
    final pot = v.potTotal;
    if (v.toCall <= 0) {
      if (st.tier >= 3 && roll < 0.5) return betTo(l, (pot * 0.5).round());
      if (st.tier == 2 && roll < 0.3) return betTo(l, (pot * 0.5).round());
      if (roll > 0.94) {
        return betTo(l, (pot * 0.5).round()); // small random bluff
      }
      return const CheckMove();
    }
    final frac = v.toCall / pot;
    final callFrac = v.toCall / v.stacks[me].clamp(1, 1 << 40);
    if (st.tier >= 4 && roll < 0.2) {
      return betTo(l, (v.currentBet * 2.5).round());
    }
    if (st.tier >= 2) {
      if (st.tier == 2 && frac > 0.9 && roll < 0.3) return const FoldMove();
      return checkOrCall(l);
    }
    if (st.tier == 1 || st.draw >= 1) {
      if (callFrac > 0.5) return const FoldMove();
      if (frac <= 0.6 || roll < 0.3) return checkOrCall(l);
      return const FoldMove();
    }
    if (frac <= 0.35 && roll < 0.35) return checkOrCall(l);
    return const FoldMove();
  }
}
