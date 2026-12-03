import 'card.dart';
import 'engine.dart';
import 'moves.dart';
import 'rng.dart';
import 'seat.dart';
import 'state.dart';
import 'view.dart';

export 'hard_bot.dart' show HardBot;

/// A bot decides from what its seat may know ([SeatView]), the legal moves
/// and a seeded random source — never from the full match state.
abstract class Bot {
  const Bot();
  Move choose(SeatView view, List<Move> legal, Rng rng);
}

/// Picks uniformly at random. For simulation tests only; never shown to players.
class RandomBot extends Bot {
  const RandomBot();
  @override
  Move choose(SeatView view, List<Move> legal, Rng rng) =>
      legal[rng.nextInt(legal.length)];
}

/// Makes sensible, simple legal moves.
class EasyBot extends Bot {
  const EasyBot();

  @override
  Move choose(SeatView v, List<Move> legal, Rng rng) {
    if (legal.length == 1) return legal.single;
    if (legal.contains(const ClaimPairMove())) return const ClaimPairMove();
    switch (v.phase) {
      case Phase.auction:
        return _bid(v, legal, maxFor: _estimate(v.myHand) - 1);
      case Phase.trumpSelect:
        return ChooseTrumpMove(_trumpChoice(v.myHand, allowSeventh: false));
      case Phase.doubleOpp:
        return const NoDoubleMove();
      case Phase.doubleBidTeam:
        return const NoRedoubleMove();
      case Phase.play:
        return _playSimple(v, legal);
      case Phase.matchEnd:
        return legal.first;
    }
  }
}

/// Bids from hand strength, keeps track of played cards and plays with its
/// partner in mind.
class MediumBot extends Bot {
  const MediumBot({this.bidAdjust = -2, this.partnerBonus = 0});

  /// Added to the hand estimate to get the highest bid (tuned by simulation).
  final int bidAdjust;

  /// Extra allowance when the partner has already bid.
  final int partnerBonus;

  @override
  Move choose(SeatView v, List<Move> legal, Rng rng) {
    if (legal.length == 1) return legal.single;
    if (legal.contains(const ClaimPairMove())) return const ClaimPairMove();
    switch (v.phase) {
      case Phase.auction:
        var maxFor = _estimate(v.myHand) + bidAdjust;
        final partnerBid = v.auction.any(
            (a) => a.seat == Seats.partner(v.seat) && !a.isPass);
        if (partnerBid) maxFor += partnerBonus;
        return _bid(v, legal, maxFor: maxFor);
      case Phase.trumpSelect:
        return ChooseTrumpMove(_trumpChoice(v.myHand, allowSeventh: true));
      case Phase.doubleOpp:
        final strong = _points(v.myHand) >= 6 && (v.bid ?? 0) >= 20;
        return strong ? const DoubleMove() : const NoDoubleMove();
      case Phase.doubleBidTeam:
        final hand = [...v.myHand, if (v.myFaceDownCard != null) v.myFaceDownCard!];
        final strong = _estimate(hand) >= (v.bid ?? 0) + 3;
        return strong ? const RedoubleMove() : const NoRedoubleMove();
      case Phase.play:
        return _playMedium(v, legal);
      case Phase.matchEnd:
        return legal.first;
    }
  }
}

// ------------------------------------------------------------------ shared

int _points(List<Card> cs) => cs.fold(0, (s, c) => s + c.points);

int _suitLen(List<Card> cs, Suit s) => cs.where((c) => c.suit == s).length;

/// Rough maximum safe bid for a 4-card hand.
int _estimate(List<Card> hand) {
  var longest = 0;
  for (final s in Suit.values) {
    final n = _suitLen(hand, s);
    if (n > longest) longest = n;
  }
  final jacks = hand.where((c) => c.rank == Rank.jack).length;
  return 11 + _points(hand) + longest + jacks;
}

/// Bids the lowest legal amount (which is a hold when this seat is the
/// holder) if it is within [maxFor]; otherwise passes.
Move _bid(SeatView v, List<Move> legal, {required int maxFor}) {
  final bids = [for (final m in legal) if (m is BidMove) m.value];
  if (bids.isEmpty) return const PassMove();
  final lowest = bids.reduce((a, b) => a < b ? a : b);
  return lowest <= maxFor ? BidMove(lowest) : const PassMove();
}

/// Trump = longest suit (ties: more points). With four different suits,
/// Joker (no trump); a weak such hand may gamble on the 7th card instead.
TrumpChoice _trumpChoice(List<Card> hand, {required bool allowSeventh}) {
  Suit? best;
  var bestLen = 0, bestScore = -1;
  for (final s in Suit.values) {
    final inSuit = hand.where((c) => c.suit == s).toList();
    if (inSuit.isEmpty) continue;
    final score = inSuit.length * 10 + _points(inSuit);
    if (score > bestScore) {
      bestScore = score;
      bestLen = inSuit.length;
      best = s;
    }
  }
  if (bestLen >= 2) {
    return TrumpChoice.values.firstWhere((c) => c.suit == best);
  }
  if (allowSeventh && _points(hand) < 2) return TrumpChoice.seventhCard;
  return TrumpChoice.joker;
}

List<Card> _playable(List<Move> legal) =>
    [for (final m in legal) if (m is PlayCardMove) m.card];

Card _lowest(List<Card> cs) => (List.of(cs)
      ..sort((a, b) {
        final p = a.points.compareTo(b.points);
        return p != 0 ? p : a.rank.strength.compareTo(b.rank.strength);
      }))
    .first;

Card _highestPoints(List<Card> cs) => (List.of(cs)
      ..sort((a, b) {
        final p = b.points.compareTo(a.points);
        return p != 0 ? p : b.rank.strength.compareTo(a.rank.strength);
      }))
    .first;

Suit? _activeTrump(SeatView v) => v.trumpRevealed ? v.trumpSuit : null;

/// Seat currently winning the trick in progress.
int _currentWinner(SeatView v) {
  final played = [for (final p in v.currentTrick) p.card];
  return v.currentTrick[trickWinnerIndex(played, activeTrump: _activeTrump(v))].seat;
}

/// Cards from [options] that would currently win the trick.
List<Card> _winners(SeatView v, List<Card> options) {
  final played = [for (final p in v.currentTrick) p.card];
  return [
    for (final c in options)
      if (trickWinnerIndex([...played, c], activeTrump: _activeTrump(v)) ==
          played.length)
        c,
  ];
}

int _trickPoints(SeatView v) => v.currentTrick.fold(0, (s, p) => s + p.card.points);

Move _playSimple(SeatView v, List<Move> legal) {
  final options = _playable(legal);
  if (options.isEmpty) return legal.first;
  if (v.currentTrick.isEmpty) {
    final jacks = options.where((c) => c.rank == Rank.jack).toList();
    return PlayCardMove(jacks.isNotEmpty ? jacks.first : _lowest(options));
  }
  final partnerWinning = _currentWinner(v) == Seats.partner(v.seat);
  if (partnerWinning) return PlayCardMove(_lowest(options));
  final winning = _winners(v, options);
  if (winning.isNotEmpty && (_trickPoints(v) > 0 || v.currentTrick.length == 3)) {
    return PlayCardMove(_lowest(winning));
  }
  if (legal.contains(const CallRevealMove()) && _trickPoints(v) >= 3) {
    return const CallRevealMove();
  }
  return PlayCardMove(_lowest(options));
}

Move _playMedium(SeatView v, List<Move> legal) {
  final options = _playable(legal);
  if (options.isEmpty) return legal.first;
  final played = <Card>{
    for (final t in v.completedTricks)
      for (final p in t.cards) p.card,
    for (final p in v.currentTrick) p.card,
  };
  final known = <Card>{...played, ...v.myHand};

  /// True if no unseen card of the same suit outranks [c].
  bool isMaster(Card c) => Card.fullDeck.every((o) =>
      o.suit != c.suit ||
      o.rank.strength <= c.rank.strength ||
      known.contains(o));

  final onBidTeam = v.bidder != null && Seats.team(v.bidder!) == Seats.team(v.seat);
  final trump = v.trumpSuit;

  if (v.currentTrick.isEmpty) {
    // Bidding team draws trumps with a master trump once revealed.
    if (onBidTeam && v.trumpRevealed && trump != null) {
      final masterTrumps = options.where((c) => c.suit == trump && isMaster(c));
      if (masterTrumps.isNotEmpty) return PlayCardMove(masterTrumps.first);
    }
    final masters = options.where((c) => c.suit != trump && isMaster(c)).toList();
    if (masters.isNotEmpty) return PlayCardMove(_highestPoints(masters));
    final pointless = options.where((c) => c.points == 0 && c.suit != trump).toList();
    return PlayCardMove(_lowest(pointless.isNotEmpty ? pointless : options));
  }

  final winnerSeat = _currentWinner(v);
  final partnerWinning = winnerSeat == Seats.partner(v.seat);
  final lastToPlay = v.currentTrick.length == 3;
  final played4 = [for (final p in v.currentTrick) p.card];
  final winningCard = played4[trickWinnerIndex(played4, activeTrump: _activeTrump(v))];
  final partnerSafe = partnerWinning &&
      (lastToPlay || (isMaster(winningCard) && _activeTrump(v) == null) ||
          (_activeTrump(v) != null && winningCard.suit == _activeTrump(v) && isMaster(winningCard)));

  if (partnerSafe) return PlayCardMove(_highestPoints(options));

  final winning = _winners(v, options);
  final points = _trickPoints(v);
  if (winning.isNotEmpty && (points > 0 || lastToPlay)) {
    return PlayCardMove(_lowest(winning));
  }

  if (legal.contains(const CallRevealMove()) && !partnerWinning) {
    final isBidder = v.seat == v.bidder;
    final holdsTrump = isBidder &&
        (v.myFaceDownCard != null ||
            v.myHand.any((c) => c.suit == v.trumpSuit));
    if ((isBidder && holdsTrump && points >= 2) || (!isBidder && points >= 3)) {
      return const CallRevealMove();
    }
  }

  if (partnerWinning) return PlayCardMove(_highestPoints(options));
  return PlayCardMove(_lowest(options));
}
