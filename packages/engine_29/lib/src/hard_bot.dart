import 'dart:math' as math;

import 'bots.dart';
import 'card.dart';
import 'engine.dart';
import 'moves.dart';
import 'rng.dart';
import 'seat.dart';
import 'state.dart';
import 'view.dart';

/// The strongest bot (Hard mode, and the partner in Easy mode).
///
/// Card play uses perfect-information Monte Carlo (PIMC): it deals many
/// "worlds" consistent with its [SeatView] (hand counts, voids shown by
/// failures to follow suit, the bidder's face-down card, the hidden trump
/// choice, and the auction), plays every legal move out to the end of the
/// hand in each world (a fast heuristic policy, then exact alpha-beta search
/// for the last tricks) and picks the move with the best average hand result
/// (made or set, with the card-point margin as a tie-break).
///
/// Bidding, trump choice and doubling are decided by the same play-outs from
/// sampled deals. Everything is derived from the view, the legal moves and
/// the given [Rng], so the bot is deterministic and never sees hidden cards.
class HardBot extends Bot {
  const HardBot({
    this.playWorlds = 100,
    this.exactCards = 12,
    this.rolloutExactCards = 12,
    this.bidWorlds = 150,
    this.trumpWorlds = 200,
    this.doubleWorlds = 150,
    this.bidThreshold = 0.5,
    this.overPartnerMargin = 0.15,
    this.doubleThreshold = 0.45,
    this.redoubleThreshold = 0.72,
    this.sacrificeFloor = 0.3,
    this.sacrificeMargin = 0.2,
  });

  /// Worlds sampled for each card-play decision.
  final int playWorlds;

  /// Search exactly (no heuristic play-out) once at most this many cards
  /// remain in the hand at the decision.
  final int exactCards;

  /// Inside a play-out, switch to exact search at this many cards.
  final int rolloutExactCards;

  /// Deals sampled for a bid decision.
  final int bidWorlds;

  /// Deals sampled for the trump choice.
  final int trumpWorlds;

  /// Deals sampled for a double/redouble decision.
  final int doubleWorlds;

  /// Bid while the estimated chance of making the contract is at least this.
  final double bidThreshold;

  /// Outbid the partner only if our chance is this much better than theirs.
  final double overPartnerMargin;

  /// Opponents double when the bidder's estimated chance is below this.
  final double doubleThreshold;

  /// The bidding team redoubles when its estimated chance is above this.
  final double redoubleThreshold;

  /// Never outbid the opponents with a chance below this.
  final double sacrificeFloor;

  /// Outbid the opponents when bidding beats letting them play by this much
  /// (in expected score).
  final double sacrificeMargin;

  @override
  Move choose(SeatView v, List<Move> legal, Rng rng) {
    if (legal.length == 1) return legal.single;
    if (legal.contains(const ClaimPairMove())) return const ClaimPairMove();
    switch (v.phase) {
      case Phase.auction:
        return _auction(v, legal, rng);
      case Phase.trumpSelect:
        return ChooseTrumpMove(_trump(v, rng));
      case Phase.doubleOpp:
        return _bidderChance(v, rng) < doubleThreshold
            ? const DoubleMove()
            : const NoDoubleMove();
      case Phase.doubleBidTeam:
        return _bidderChance(v, rng) > redoubleThreshold
            ? const RedoubleMove()
            : const NoRedoubleMove();
      case Phase.play:
        return _play(v, legal, rng);
      case Phase.matchEnd:
        return legal.first;
    }
  }

  // ------------------------------------------------------------- auction

  Move _auction(SeatView v, List<Move> legal, Rng rng) {
    final bids = [for (final m in legal) if (m is BidMove) m.value];
    if (bids.isEmpty) return const PassMove();
    final lowest = bids.reduce(math.min);
    final me = v.seat;
    final partner = Seats.partner(me);
    final deals = _sampleDeals(v, rng, bidWorlds);
    final sim = _Sim();
    // My team's points with me as bidder, per deal and trump option.
    final pts = [
      for (final d in deals)
        [
          for (final o in TrumpChoice.values)
            _playDeal(d, me, lowest, o, sim, rng),
        ],
    ];
    double chance(int target) {
      var best = 0.0;
      for (var o = 0; o < 6; o++) {
        var w = 0.0, tot = 0.0;
        for (var i = 0; i < deals.length; i++) {
          tot += deals[i].weight;
          if (pts[i][o] >= target) w += deals[i].weight;
        }
        if (tot > 0 && w / tot > best) best = w / tot;
      }
      return best;
    }

    final mine = chance(lowest);
    final hb = v.highBid, hbSeat = v.highBidder;
    // Chance that [seat] makes the standing bid with a guessed trump.
    double standing(int seat) {
      var w = 0.0, tot = 0.0;
      for (final d in deals) {
        final o = _modelChoice(d.first[seat], rng);
        tot += d.weight;
        if (_playDeal(d, seat, hb!, o, sim, rng) >= hb) w += d.weight;
      }
      return tot > 0 ? w / tot : 0.0;
    }

    if (hb != null && hbSeat == partner) {
      // Taking the contract from the partner only raises it; do so only
      // when we are clearly the better bidder.
      if (mine < bidThreshold) return const PassMove();
      if (mine < standing(partner) + overPartnerMargin) {
        return const PassMove();
      }
      return BidMove(lowest);
    }
    if (mine >= bidThreshold) return BidMove(lowest);
    if (hb != null && hbSeat != null && mine >= sacrificeFloor) {
      // Passing lets the opponents play: worth (1 - 2q) to us; bidding is
      // worth (2p - 1). Outbid them when that is better.
      final q = standing(hbSeat);
      if (2 * mine - 1 > 1 - 2 * q + sacrificeMargin) return BidMove(lowest);
    }
    return const PassMove();
  }

  // --------------------------------------------------------- trump choice

  TrumpChoice _trump(SeatView v, Rng rng) {
    final deals = _sampleDeals(v, rng, trumpWorlds);
    final sim = _Sim();
    final bid = v.bid!;
    var best = TrumpChoice.values.first;
    var bestScore = double.negativeInfinity;
    final made = List<double>.filled(6, 0);
    final points = List<double>.filled(6, 0);
    var tot = 0.0;
    for (final d in deals) {
      tot += d.weight;
      for (final o in TrumpChoice.values) {
        final p = _playDeal(d, v.seat, bid, o, sim, rng);
        if (p >= bid) made[o.index] += d.weight;
        points[o.index] += d.weight * p;
      }
    }
    if (tot <= 0) return best;
    for (final o in TrumpChoice.values) {
      final score = made[o.index] / tot + points[o.index] / tot / 1000;
      if (score > bestScore) {
        bestScore = score;
        best = o;
      }
    }
    return best;
  }

  // ------------------------------------------------------------- doubling

  /// Estimated chance that the bidding team makes its contract.
  double _bidderChance(SeatView v, Rng rng) {
    final bidder = v.bidder!;
    final bid = v.bid!;
    final deals = _sampleDeals(v, rng, doubleWorlds);
    final sim = _Sim();
    var w = 0.0, tot = 0.0;
    for (final d in deals) {
      final o = v.seat == bidder
          ? v.trumpChoice!
          : _modelChoice(d.first[bidder], rng);
      tot += d.weight;
      if (_playDeal(d, bidder, bid, o, sim, rng) >= bid) w += d.weight;
    }
    return tot > 0 ? w / tot : 0.5;
  }

  // ---------------------------------------------------------------- play

  Move _play(SeatView v, List<Move> legal, Rng rng) {
    final cardMoves = [
      for (final m in legal)
        if (m is PlayCardMove) _ci(m.card),
    ];
    final hasCall = legal.contains(const CallRevealMove());
    if (!hasCall && cardMoves.length == 1) {
      return PlayCardMove(Card.fullDeck[cardMoves.single]);
    }
    final worlds = _sampleWorlds(v, rng, playWorlds);
    final me = v.seat;
    final sign = Seats.team(me) == Seats.team(v.bidder!) ? 1 : -1;
    final ev = _Evaluator(exactCards, rolloutExactCards);
    final cardSum = List<double>.filled(32, 0);
    final callSum = List.generate(5, (_) => List<double>.filled(32, 0));
    final callSeen = List.generate(5, (_) => List<bool>.filled(32, false));
    var total = 0.0;
    final s1 = _Sim(), s2 = _Sim();
    for (final w in worlds) {
      total += w.weight;
      for (final c in cardMoves) {
        s1.copyFrom(w.sim);
        s1.play(c);
        cardSum[c] += w.weight * sign * ev.value(s1);
      }
      if (hasCall) {
        final g = w.sim.trump < 0 ? 4 : w.sim.trump;
        s1.copyFrom(w.sim);
        s1.callReveal();
        s1.autoClaim();
        var follow = s1.legal() & _cardBits;
        while (follow != 0) {
          final f = _top(follow);
          follow &= follow - 1;
          s2.copyFrom(s1);
          s2.play(f);
          callSum[g][f] += w.weight * sign * ev.value(s2);
          callSeen[g][f] = true;
        }
      }
    }
    Move best = PlayCardMove(Card.fullDeck[cardMoves.first]);
    var bestVal = double.negativeInfinity;
    for (final c in cardMoves) {
      if (cardSum[c] > bestVal) {
        bestVal = cardSum[c];
        best = PlayCardMove(Card.fullDeck[c]);
      }
    }
    if (hasCall) {
      var callVal = 0.0;
      for (var g = 0; g < 5; g++) {
        var m = double.negativeInfinity;
        for (var f = 0; f < 32; f++) {
          if (callSeen[g][f] && callSum[g][f] > m) m = callSum[g][f];
        }
        if (m != double.negativeInfinity) callVal += m;
      }
      if (callVal > bestVal) best = const CallRevealMove();
    }
    if (total <= 0) return legal.first;
    return best;
  }
}

// ===================================================================
// Card encoding: index = suit * 8 + rank index (J=0 … 7=7), so a lower
// index within a suit is a stronger card. Hands are 32-bit masks.

const int _cardBits = 0xFFFFFFFF;
const int _callBit = 1 << 32;
const List<int> _rankPts = [3, 2, 1, 1, 0, 0, 0, 0];

int _ci(Card c) => c.suit.index * 8 + c.rank.index;
int _sm(int suit) => 0xFF << (suit << 3);

/// Strongest card in a non-empty mask of one suit (lowest index).
int _top(int m) => (m & -m).bitLength - 1;

/// Weakest card in a non-empty mask of one suit (highest index).
int _bottom(int m) => m.bitLength - 1;

/// Cards of the same suit that beat [c].
int _stronger(int c) => ((1 << c) - 1) & _sm(c >> 3);

int _pop(int m) {
  var n = 0;
  while (m != 0) {
    m &= m - 1;
    n++;
  }
  return n;
}

int _maskPts(int m) =>
    _pop(m & 0x01010101) * 3 + _pop(m & 0x02020202) * 2 + _pop(m & 0x0C0C0C0C);

int _cardPts(int c) => _rankPts[c & 7];

/// Rank strength 0 (seven) … 7 (jack).
int _strength(int c) => 7 - (c & 7);

int _maskOf(Iterable<Card> cs) {
  var m = 0;
  for (final c in cs) {
    m |= 1 << _ci(c);
  }
  return m;
}

// ===================================================================
// Fast mutable play-phase simulator (RULES.md §7–§9).

class _Sim {
  final List<int> hand = List<int>.filled(4, 0);
  final List<int> trick = List<int>.filled(4, 0);
  final List<int> pts = List<int>.filled(2, 0);
  int faceDown = -1;
  int bidder = 0;

  /// Trump suit (also while hidden); -1 for Joker (no trump).
  int trump = -1;
  int bid = minBid;
  bool revealed = false;
  bool mustTrump = false;
  int trickLen = 0;
  int leader = 0;
  int turn = 0;
  int trickNo = 1;
  int pairBy = -1;

  void copyFrom(_Sim o) {
    hand[0] = o.hand[0];
    hand[1] = o.hand[1];
    hand[2] = o.hand[2];
    hand[3] = o.hand[3];
    trick[0] = o.trick[0];
    trick[1] = o.trick[1];
    trick[2] = o.trick[2];
    trick[3] = o.trick[3];
    pts[0] = o.pts[0];
    pts[1] = o.pts[1];
    faceDown = o.faceDown;
    bidder = o.bidder;
    trump = o.trump;
    bid = o.bid;
    revealed = o.revealed;
    mustTrump = o.mustTrump;
    trickLen = o.trickLen;
    leader = o.leader;
    turn = o.turn;
    trickNo = o.trickNo;
    pairBy = o.pairBy;
  }

  bool get done => trickNo > 8;

  int get cardsLeft => 32 - 4 * (trickNo - 1) - trickLen;

  /// [seat]'s cards including the bidder's face-down card.
  int eff(int seat) =>
      seat == bidder && faceDown >= 0 ? hand[seat] | (1 << faceDown) : hand[seat];

  /// Claiming the pair is always right, so the simulator does it at once.
  void autoClaim() {
    if (pairBy >= 0 || !revealed || trump < 0) return;
    final kq = (1 << (trump * 8 + 4)) | (1 << (trump * 8 + 5));
    if (hand[turn] & kq == kq) pairBy = turn;
  }

  /// Legal card mask for the seat on turn, plus [_callBit] if it may call.
  int legal() {
    final h = hand[turn];
    if (mustTrump) {
      final t = h & _sm(trump);
      return t != 0 ? t : h;
    }
    final fd = turn == bidder ? faceDown : -1;
    if (trickLen == 0) {
      if (h == 0 && fd >= 0) return 1 << fd;
      return h;
    }
    final led = trick[0] >> 3;
    final inSuit = h & _sm(led);
    if (inSuit != 0) return inSuit;
    if (fd >= 0 && ((fd >> 3) == led || h == 0)) return 1 << fd;
    return revealed ? h : h | _callBit;
  }

  void callReveal() {
    revealed = true;
    if (faceDown >= 0) {
      hand[bidder] |= 1 << faceDown;
      faceDown = -1;
    }
    mustTrump = trump >= 0;
  }

  void play(int c) {
    if (turn == bidder && c == faceDown) {
      revealed = true;
      faceDown = -1;
    } else {
      hand[turn] &= ~(1 << c);
    }
    mustTrump = false;
    trick[trickLen++] = c;
    if (trickLen < 4) {
      turn = (turn + 1) & 3;
      return;
    }
    final w = (leader + winnerIndex(4, revealed ? trump : -1)) & 3;
    pts[w & 1] += _cardPts(trick[0]) +
        _cardPts(trick[1]) +
        _cardPts(trick[2]) +
        _cardPts(trick[3]);
    trickLen = 0;
    leader = w;
    turn = w;
    trickNo++;
  }

  int winnerIndex(int n, int active) {
    final led = trick[0] >> 3;
    var best = 0;
    for (var i = 1; i < n; i++) {
      if (_beats(trick[i], trick[best], led, active)) best = i;
    }
    return best;
  }

  int get target {
    var t = bid;
    if (pairBy >= 0) t += (pairBy & 1) == (bidder & 1) ? -4 : 4;
    return t.clamp(minBid, maxBid);
  }

  /// Hand result from the bidding team's side: ±1000 for made/set plus the
  /// card-point margin.
  int value() {
    final bt = bidder & 1;
    final made = pts[bt] >= target;
    return (made ? 1000 : -1000) + pts[bt] - pts[1 - bt];
  }
}

bool _beats(int c, int best, int led, int active) {
  final cs = c >> 3, bs = best >> 3;
  final cT = cs == active, bT = bs == active;
  if (cT != bT) return cT;
  if (cT) return c < best;
  if (cs != led) return false;
  if (bs != led) return true;
  return c < best;
}

// ===================================================================
// Heuristic play-out policy. It plays with full knowledge of the sampled
// world, which keeps it fast and reasonably strong.

int _policy(_Sim s) {
  final legal = s.legal();
  final cards = legal & _cardBits;
  final canCall = legal & _callBit != 0;
  if (!canCall && cards & (cards - 1) == 0) return _top(cards);
  final seat = s.turn;
  final partner = seat ^ 2;
  final o1 = (seat + 1) & 3, o3 = (seat + 3) & 3;
  final t = s.trump;
  final tm = t >= 0 ? _sm(t) : 0;
  final e1 = s.eff(o1), e3 = s.eff(o3), ep = s.eff(partner);
  final opp = e1 | e3;
  final others = opp | ep;

  bool ruffable(int e, int suit) =>
      tm != 0 && suit != t && (e & _sm(suit)) == 0 && (e & tm) != 0;

  if (s.trickLen == 0) {
    // Draw trumps with a master trump once trump is a revealed suit.
    if (s.revealed && tm != 0) {
      final myT = cards & tm;
      if (myT != 0 && (opp & tm) != 0) {
        final top = _top(myT);
        if (others & _stronger(top) == 0) return top;
      }
    }
    var best = -1, bestScore = -1;
    for (var suit = 0; suit < 4; suit++) {
      if (suit == t) continue;
      final mine = cards & _sm(suit);
      if (mine == 0) continue;
      if (ruffable(e1, suit) || ruffable(e3, suit)) continue;
      final top = _top(mine);
      if (opp & _stronger(top) == 0 && ep & _stronger(top) == 0) {
        // A master card: cash it.
        final score = 10 + _cardPts(top) * 2 + (opp & _sm(suit) != 0 ? 1 : 0);
        if (score > bestScore) {
          bestScore = score;
          best = top;
        }
        continue;
      }
      final pm = ep & _sm(suit);
      if (pm != 0 && opp & _stronger(_top(pm)) == 0) {
        // Partner holds the master: lead low to it.
        final low = _bottom(mine);
        final score = 5 - _cardPts(low);
        if (score > bestScore) {
          bestScore = score;
          best = low;
        }
      } else if (pm == 0 &&
          ep & tm != 0 &&
          opp & _sm(suit) != 0 &&
          suit != t) {
        // Partner can ruff.
        final low = _bottom(mine);
        final score = 4 - _cardPts(low);
        if (score > bestScore) {
          bestScore = score;
          best = low;
        }
      }
    }
    if (best >= 0) return best;
    final pool = tm != 0 && cards & ~tm != 0 ? cards & ~tm : cards;
    return _cheapest(pool);
  }

  final active = s.revealed ? t : -1;
  final led = s.trick[0] >> 3;
  final bi = s.winnerIndex(s.trickLen, active);
  final best = s.trick[bi];
  final winnerSeat = (s.leader + bi) & 3;
  var trickMask = 0;
  var trickPts = 0;
  for (var i = 0; i < s.trickLen; i++) {
    trickMask |= 1 << s.trick[i];
    trickPts += _cardPts(s.trick[i]);
  }
  final after = 3 - s.trickLen;

  bool canBeat(int x, int b) {
    final ex = s.eff(x);
    final inLed = ex & _sm(led);
    final bT = active >= 0 && (b >> 3) == active;
    if (inLed != 0) {
      if (bT && led != active) return false;
      return inLed & _stronger(b) != 0;
    }
    if (tm == 0) return false;
    final xt = ex & tm;
    if (xt == 0) return false;
    if (active >= 0) return !bT || xt & _stronger(b) != 0;
    // Hidden trump: x could call and ruff.
    final tt = (trickMask | (1 << b)) & tm;
    return tt == 0 || xt & _stronger(_top(tt)) != 0;
  }

  bool oppCanBeat(int b) {
    for (var k = 1; k <= after; k++) {
      final x = (seat + k) & 3;
      if ((x & 1) != (seat & 1) && canBeat(x, b)) return true;
    }
    return false;
  }

  final following = cards & _sm(led) != 0;
  final keepTrumps = !following && tm != 0 && cards & ~tm != 0;

  if (winnerSeat == partner && !oppCanBeat(best)) {
    final pool = keepTrumps ? cards & ~tm : cards;
    return _richest(pool);
  }
  var winners = 0;
  var m = cards;
  while (m != 0) {
    final c = _top(m);
    m &= m - 1;
    if (_beats(c, best, led, active)) winners |= 1 << c;
  }
  if (winners != 0) {
    var safe = 0;
    m = winners;
    while (m != 0) {
      final c = _top(m);
      m &= m - 1;
      if (!oppCanBeat(c)) safe |= 1 << c;
    }
    if (safe != 0) return _cheapestWinner(safe, tm);
    if (trickPts >= 2) return _strongestWinner(winners, tm);
  }
  if (canCall && tm != 0 && winnerSeat != partner) {
    final myT = s.eff(seat) & tm;
    if (myT != 0) {
      // After a reveal, trump cards already in the trick count too.
      final tt = trickMask & tm;
      final topMine = _top(myT);
      if ((tt == 0 || topMine < _top(tt)) && (trickPts >= 1 || s.trickNo >= 6)) {
        return 32;
      }
    }
  }
  final pool = keepTrumps ? cards & ~tm : cards;
  return _cheapest(pool);
}

/// Lowest-value card: fewest points, then lowest rank.
int _cheapest(int m) {
  var best = -1, bestCost = 1 << 30;
  while (m != 0) {
    final c = _top(m);
    m &= m - 1;
    final cost = _cardPts(c) * 8 + _strength(c);
    if (cost < bestCost) {
      bestCost = cost;
      best = c;
    }
  }
  return best;
}

/// Most points, then lowest rank.
int _richest(int m) {
  var best = -1, bestScore = -1;
  while (m != 0) {
    final c = _top(m);
    m &= m - 1;
    final score = _cardPts(c) * 8 + 7 - _strength(c);
    if (score > bestScore) {
      bestScore = score;
      best = c;
    }
  }
  return best;
}

int _cheapestWinner(int m, int tm) {
  final plain = m & ~tm;
  final pool = plain != 0 ? plain : m;
  var best = -1, bestS = 99;
  var x = pool;
  while (x != 0) {
    final c = _top(x);
    x &= x - 1;
    if (_strength(c) < bestS) {
      bestS = _strength(c);
      best = c;
    }
  }
  return best;
}

int _strongestWinner(int m, int tm) {
  final trumps = m & tm;
  final pool = trumps != 0 ? trumps : m;
  return _top(pool);
}

// ===================================================================
// Evaluation: heuristic play-out, then exact alpha-beta for the end.

class _Evaluator {
  _Evaluator(this.exactCards, this.rolloutExactCards);

  final int exactCards;
  final int rolloutExactCards;
  final List<_Sim> _stack = List.generate(48, (_) => _Sim());

  /// Bidding team's value of [s] (which is not modified).
  int value(_Sim s) {
    final root = _stack[0];
    root.copyFrom(s);
    if (root.cardsLeft > exactCards) {
      while (!root.done && root.cardsLeft > rolloutExactCards) {
        root.autoClaim();
        final m = _policy(root);
        if (m == 32) {
          root.callReveal();
        } else {
          root.play(m);
        }
      }
    }
    return _search(0, -100000, 100000);
  }

  int _search(int depth, int alpha, int beta) {
    final s = _stack[depth];
    if (s.done) return s.value();
    s.autoClaim();
    final legal = s.legal();
    final maxing = (s.turn & 1) == (s.bidder & 1);
    final child = _stack[depth + 1];
    final first = _policy(s);
    var best = maxing ? -100000 : 100000;
    var rest = (legal & _cardBits) & ~(first < 32 ? 1 << first : 0);
    final callLeft = legal & _callBit != 0 && first != 32;
    var m = first;
    var stage = 0; // 0: policy move, 1: other cards, 2: call
    while (true) {
      child.copyFrom(s);
      if (m == 32) {
        child.callReveal();
      } else {
        child.play(m);
      }
      final v = _search(depth + 1, alpha, beta);
      if (maxing) {
        if (v > best) best = v;
        if (best > alpha) alpha = best;
      } else {
        if (v < best) best = v;
        if (best < beta) beta = best;
      }
      if (alpha >= beta) break;
      if (stage <= 1 && rest != 0) {
        stage = 1;
        m = _top(rest);
        rest &= rest - 1;
      } else if (stage <= 1 && callLeft) {
        stage = 2;
        m = 32;
      } else {
        break;
      }
    }
    return best;
  }
}

// ===================================================================
// Sampling worlds.

double _sigmoid(double x) => 1 / (1 + math.exp(-x));

/// Rough strength of a 4-card first deal (as MediumBot measures it).
int _estimate(int f4) {
  var longest = 0;
  for (var s = 0; s < 4; s++) {
    final n = _pop(f4 & _sm(s));
    if (n > longest) longest = n;
  }
  return 11 + _maskPts(f4) + longest + _pop(f4 & 0x01010101);
}

/// Likelihood of [seat]'s public auction and doubling calls if its first
/// four cards were [f4]. Soft, so unusual bidders do not break sampling.
double _callWeight(SeatView v, int seat, int f4) {
  final est = _estimate(f4);
  var w = 1.0;
  int? hb, hbSeat;
  for (final a in v.auction) {
    if (a.seat == seat) {
      if (a.isPass) {
        if (hbSeat == null || hbSeat != Seats.partner(seat)) {
          final m = hb == null ? minBid : hb + 1;
          w *= 1 - _sigmoid((est - 2 - m + 0.5) / 1.5);
        }
      } else {
        w *= _sigmoid((est - 2 - a.bid! + 0.5) / 1.5);
      }
    }
    if (!a.isPass) {
      hb = a.bid;
      hbSeat = a.seat;
    }
  }
  if (v.doubledBy == seat) w *= _sigmoid((_maskPts(f4) - 4.5) / 1.5);
  if (v.redoubledBy == seat) w *= _sigmoid((est - (v.bid ?? minBid) - 1) / 1.5);
  return math.max(w, 1e-4);
}

/// A likely trump choice for a bidder whose first four cards are [f4]:
/// usually its longest suit, sometimes something else.
TrumpChoice _modelChoice(int f4, Rng rng) {
  var bestSuit = -1, bestScore = -1, bestLen = 0;
  for (var s = 0; s < 4; s++) {
    final inSuit = f4 & _sm(s);
    final n = _pop(inSuit);
    if (n == 0) continue;
    final score = n * 10 + _maskPts(inSuit);
    if (score > bestScore) {
      bestScore = score;
      bestSuit = s;
      bestLen = n;
    }
  }
  if (rng.nextInt(100) < 80) {
    if (bestLen >= 2) return TrumpChoice.values[bestSuit];
    return TrumpChoice.joker;
  }
  // Otherwise spread over the suits by length (and a little Joker).
  final weights = [for (var s = 0; s < 4; s++) _pop(f4 & _sm(s)) * 4 + 1, 2];
  var r = rng.nextInt(weights.fold(0, (a, b) => a + b));
  for (var i = 0; i < 5; i++) {
    r -= weights[i];
    if (r < 0) return TrumpChoice.values[i];
  }
  return TrumpChoice.joker;
}

/// A sampled pre-play deal: each seat's first four cards and second batch
/// (in deal order, so the 7th card is `second[seat][2]`).
class _Deal {
  _Deal(this.first, this.second, this.weight);
  final List<int> first;
  final List<List<int>> second;
  final double weight;
}

void _shuffle(List<int> a, Rng rng) {
  for (var i = a.length - 1; i > 0; i--) {
    final j = rng.nextInt(i + 1);
    final t = a[i];
    a[i] = a[j];
    a[j] = t;
  }
}

/// Deals consistent with a pre-play view (only first-deal cards are known).
List<_Deal> _sampleDeals(SeatView v, Rng rng, int n) {
  final me = v.seat;
  final myMask = _maskOf(v.myHand);
  final unseen = [
    for (var c = 0; c < 32; c++)
      if (myMask & (1 << c) == 0) c,
  ];
  final deals = <_Deal>[];
  for (var i = 0; i < n; i++) {
    _shuffle(unseen, rng);
    final first = List<int>.filled(4, 0);
    var k = 0;
    for (var s = 0; s < 4; s++) {
      if (s == me) {
        first[s] = myMask;
        continue;
      }
      for (var j = 0; j < 4; j++) {
        first[s] |= 1 << unseen[k++];
      }
    }
    final second = [
      for (var s = 0; s < 4; s++) [for (var j = 0; j < 4; j++) unseen[k++]],
    ];
    var w = 1.0;
    for (var s = 0; s < 4; s++) {
      if (s != me) w *= _callWeight(v, s, first[s]);
    }
    deals.add(_Deal(first, second, w));
  }
  return deals;
}

/// Plays a whole hand from deal [d] with [bidder] choosing [choice];
/// returns the bidding team's card points.
int _playDeal(
    _Deal d, int bidder, int bid, TrumpChoice choice, _Sim s, Rng rng) {
  for (var x = 0; x < 4; x++) {
    var m = d.first[x];
    for (final c in d.second[x]) {
      m |= 1 << c;
    }
    s.hand[x] = m;
  }
  s.faceDown = -1;
  if (choice == TrumpChoice.seventhCard) {
    final fd = d.second[bidder][2];
    s.faceDown = fd;
    s.hand[bidder] &= ~(1 << fd);
    s.trump = fd >> 3;
  } else {
    s.trump = choice.suit?.index ?? -1;
  }
  s.bidder = bidder;
  s.bid = bid;
  s.revealed = false;
  s.mustTrump = false;
  s.trickLen = 0;
  s.leader = Seats.next(bidder);
  s.turn = s.leader;
  s.trickNo = 1;
  s.pts[0] = 0;
  s.pts[1] = 0;
  s.pairBy = -1;
  while (!s.done) {
    s.autoClaim();
    final m = _policy(s);
    if (m == 32) {
      s.callReveal();
    } else {
      s.play(m);
    }
  }
  return s.pts[bidder & 1];
}

/// A sampled play-phase world.
class _World {
  _World(this.sim, this.weight);
  final _Sim sim;
  final double weight;
}

/// Worlds consistent with a play-phase view.
List<_World> _sampleWorlds(SeatView v, Rng rng, int n) {
  final me = v.seat;
  final bidder = v.bidder!;
  final isBidder = me == bidder;
  final trumpKnown = isBidder || v.trumpRevealed;

  var played = 0;
  final playedBy = List<int>.filled(4, 0);
  final voids = List<int>.filled(5, 0); // suit bits; slot 4 = face-down
  void scanTrick(List<PlayedCard> t) {
    if (t.isEmpty) return;
    final led = t.first.card.suit.index;
    for (final p in t) {
      final c = _ci(p.card);
      played |= 1 << c;
      playedBy[p.seat] |= 1 << c;
      if (p.card.suit.index != led) voids[p.seat] |= 1 << led;
    }
  }

  for (final t in v.completedTricks) {
    scanTrick(t.cards);
  }
  scanTrick(v.currentTrick);

  // A caller who then played a non-trump held no trump.
  final trumpSuit = trumpKnown ? v.trumpSuit?.index ?? -1 : -1;
  if (v.trumpRevealed &&
      !v.revealForced &&
      v.revealedBy != null &&
      v.revealTrick != null &&
      trumpSuit >= 0) {
    final tricks = [
      ...v.completedTricks.map((t) => t.cards),
      v.currentTrick,
    ];
    if (v.revealTrick! - 1 < tricks.length) {
      for (final p in tricks[v.revealTrick! - 1]) {
        if (p.seat == v.revealedBy && p.card.suit.index != trumpSuit) {
          voids[p.seat] |= 1 << trumpSuit;
        }
      }
    }
  }

  final myMask = _maskOf(v.myHand);
  var known = played | myMask;
  if (v.myFaceDownCard != null) known |= 1 << _ci(v.myFaceDownCard!);

  // The revealed 7th card stays public while it is in the bidder's hand.
  var fixedBidder = 0;
  final rc = v.revealedTrumpCard;
  if (!isBidder && rc != null && played & (1 << _ci(rc)) == 0) {
    fixedBidder = 1 << _ci(rc);
    known |= fixedBidder;
  }
  final hiddenFaceDown = !isBidder && v.hasFaceDownCard;
  // The bidder could not follow these suits, so the face-down card is not
  // of them either.
  voids[4] = voids[bidder];

  final cap = List<int>.filled(5, 0);
  for (var x = 0; x < 4; x++) {
    if (x == me) continue;
    cap[x] = v.handCounts[x] - (x == bidder ? _pop(fixedBidder) : 0);
  }
  if (hiddenFaceDown) cap[4] = 1;

  final unseen = [
    for (var c = 0; c < 32; c++)
      if (known & (1 << c) == 0) c,
  ];

  final active = v.currentTrick.isEmpty ? v.turn! : v.currentTrick.first.seat;
  final worlds = <_World>[];
  for (var i = 0; i < n; i++) {
    final slots = _dealSlots(unseen, cap, voids, rng);
    final s = _Sim();
    for (var x = 0; x < 4; x++) {
      s.hand[x] = x == me ? myMask : slots[x];
    }
    s.hand[bidder] |= fixedBidder;
    s.bidder = bidder;
    s.bid = v.bid!;
    s.revealed = v.trumpRevealed;
    s.mustTrump = v.mustPlayTrump;
    s.faceDown = isBidder
        ? (v.myFaceDownCard == null ? -1 : _ci(v.myFaceDownCard!))
        : (hiddenFaceDown ? _top(slots[4]) : -1);
    for (var k = 0; k < v.currentTrick.length; k++) {
      s.trick[k] = _ci(v.currentTrick[k].card);
    }
    s.trickLen = v.currentTrick.length;
    s.leader = active;
    s.turn = v.turn!;
    s.trickNo = v.trickNumber;
    s.pts[0] = v.cardPoints[0];
    s.pts[1] = v.cardPoints[1];
    s.pairBy = v.pairClaimedBy ?? -1;

    // Weight by the auction, guessing which of each seat's cards were its
    // first four.
    var w = 1.0;
    final f4 = List<int>.filled(4, 0);
    for (var x = 0; x < 4; x++) {
      if (x == me) continue;
      var all = s.hand[x] | playedBy[x];
      if (x == bidder) {
        if (s.faceDown >= 0) all &= ~(1 << s.faceDown);
        if (v.revealedTrumpCard != null) {
          all &= ~(1 << _ci(v.revealedTrumpCard!));
        }
      }
      f4[x] = _pickBits(all, 4, rng);
      w *= _callWeight(v, x, f4[x]);
    }

    if (trumpKnown) {
      s.trump = trumpSuit;
    } else if (hiddenFaceDown) {
      s.trump = s.faceDown >> 3;
    } else {
      final o = _modelChoice(f4[bidder], rng);
      s.trump = o == TrumpChoice.seventhCard ? -1 : o.suit?.index ?? -1;
    }
    worlds.add(_World(s, w));
  }
  return worlds;
}

/// A random subset of [k] set bits of [m] (all of them if fewer).
int _pickBits(int m, int k, Rng rng) {
  final bits = <int>[];
  while (m != 0) {
    bits.add(_top(m));
    m &= m - 1;
  }
  if (bits.length <= k) {
    var r = 0;
    for (final b in bits) {
      r |= 1 << b;
    }
    return r;
  }
  var r = 0;
  for (var i = 0; i < k; i++) {
    final j = i + rng.nextInt(bits.length - i);
    final t = bits[i];
    bits[i] = bits[j];
    bits[j] = t;
    r |= 1 << bits[i];
  }
  return r;
}

/// Deals [unseen] into slots 0–4 with capacities [cap], avoiding suits in
/// [voids]. Falls back to ignoring voids if they cannot all be honoured.
List<int> _dealSlots(List<int> unseen, List<int> cap, List<int> voids, Rng rng) {
  final cards = List<int>.of(unseen);
  for (var attempt = 0; attempt < 40; attempt++) {
    _shuffle(cards, rng);
    final ignoreVoids = attempt >= 30;
    int eligible(int c) {
      var n = 0;
      for (var x = 0; x < 5; x++) {
        if (cap[x] > 0 && (ignoreVoids || voids[x] & (1 << (c >> 3)) == 0)) {
          n++;
        }
      }
      return n;
    }

    final order = List<int>.of(cards);
    if (!ignoreVoids) {
      final e = {for (final c in order) c: eligible(c)};
      order.sort((a, b) => e[a]!.compareTo(e[b]!));
    }
    final left = List<int>.of(cap);
    final out = List<int>.filled(5, 0);
    var ok = true;
    for (final c in order) {
      var tot = 0;
      for (var x = 0; x < 5; x++) {
        if (left[x] > 0 && (ignoreVoids || voids[x] & (1 << (c >> 3)) == 0)) {
          tot += left[x];
        }
      }
      if (tot == 0) {
        ok = false;
        break;
      }
      var r = rng.nextInt(tot);
      for (var x = 0; x < 5; x++) {
        if (left[x] > 0 && (ignoreVoids || voids[x] & (1 << (c >> 3)) == 0)) {
          r -= left[x];
          if (r < 0) {
            out[x] |= 1 << c;
            left[x]--;
            break;
          }
        }
      }
    }
    if (ok) return out;
  }
  // Unreachable in practice: capacities always sum to the unseen count.
  return List<int>.filled(5, 0);
}

// ===================================================================
// Test hook (not exported from the package).

_Sim _simFromState(MatchState s) {
  final sim = _Sim();
  for (var x = 0; x < 4; x++) {
    sim.hand[x] = _maskOf(s.hands[x]);
  }
  sim.faceDown = s.faceDown == null ? -1 : _ci(s.faceDown!);
  sim.bidder = s.bidder!;
  sim.trump = s.trumpSuit?.index ?? -1;
  sim.bid = s.bid!;
  sim.revealed = s.trumpRevealed;
  sim.mustTrump = s.mustPlayTrump;
  for (var k = 0; k < s.currentTrick.length; k++) {
    sim.trick[k] = _ci(s.currentTrick[k].card);
  }
  sim.trickLen = s.currentTrick.length;
  sim.leader = s.currentTrick.isEmpty ? s.turn! : s.currentTrick.first.seat;
  sim.turn = s.turn!;
  sim.trickNo = s.trickNumber;
  sim.pts[0] = s.cardPoints[0];
  sim.pts[1] = s.cardPoints[1];
  sim.pairBy = s.pairClaimedBy ?? -1;
  return sim;
}

/// Checks HardBot's internal simulator against the engine for a play-phase
/// state [s] (before) and the engine's state [after] applying [move].
/// Returns a description of the first disagreement, or null.
String? debugCheckHardBotSim(MatchState s, Move move, MatchState after) {
  final sim = _simFromState(s);
  final legal = Engine.legalActions(s, s.turn!);
  var expected = 0;
  for (final m in legal) {
    if (m is PlayCardMove) expected |= 1 << _ci(m.card);
    if (m is CallRevealMove) expected |= _callBit;
  }
  if (sim.legal() != expected) {
    return 'legal moves differ: sim ${sim.legal()} engine $expected';
  }
  switch (move) {
    case PlayCardMove(:final card):
      sim.play(_ci(card));
    case CallRevealMove():
      sim.callReveal();
    case ClaimPairMove():
      sim.pairBy = sim.turn;
    default:
      return 'unexpected move $move';
  }
  if (after.phase != Phase.play || after.handNumber != s.handNumber) {
    if (!sim.done) return 'engine finished the hand, simulator did not';
    final r = after.lastHandResult!;
    if (r.cardPoints![0] != sim.pts[0] || r.cardPoints![1] != sim.pts[1]) {
      return 'final points differ';
    }
    if (r.target != sim.target) return 'targets differ';
    if ((r.scoreChange! > 0) != (sim.value() > 0)) return 'results differ';
    return null;
  }
  final want = _simFromState(after);
  for (var x = 0; x < 4; x++) {
    if (want.hand[x] != sim.hand[x]) return 'hand $x differs';
  }
  if (want.faceDown != sim.faceDown ||
      want.revealed != sim.revealed ||
      want.mustTrump != sim.mustTrump ||
      want.turn != sim.turn ||
      want.trickNo != sim.trickNo ||
      want.trickLen != sim.trickLen ||
      want.leader != sim.leader ||
      want.pts[0] != sim.pts[0] ||
      want.pts[1] != sim.pts[1] ||
      want.pairBy != sim.pairBy) {
    return 'state differs after $move';
  }
  return null;
}
