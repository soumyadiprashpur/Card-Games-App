import 'card.dart';
import 'moves.dart';
import 'rng.dart';
import 'seat.dart';
import 'state.dart';
import 'view.dart';

const int minBid = 16;
const int maxBid = 28;
const int matchWinScore = 6;

enum RejectCode { matchOver, wrongVersion, notYourTurn, illegalMove }

sealed class ApplyResult {
  const ApplyResult();
}

class Accepted extends ApplyResult {
  const Accepted(this.state);
  final MatchState state;
}

class Rejected extends ApplyResult {
  const Rejected(this.code, this.reason);
  final RejectCode code;
  final String reason;
  @override
  String toString() => 'Rejected(${code.name}: $reason)';
}

/// Index of the winning card in a trick (RULES.md §7.2).
///
/// [activeTrump] is the trump suit if trump has been revealed (a reveal
/// partway through a trick applies to the whole trick), otherwise `null`.
int trickWinnerIndex(List<Card> trick, {Suit? activeTrump}) {
  final led = trick.first.suit;
  var best = 0;
  for (var i = 1; i < trick.length; i++) {
    if (_beats(trick[i], trick[best], led, activeTrump)) best = i;
  }
  return best;
}

bool _beats(Card c, Card best, Suit led, Suit? trump) {
  final cTrump = trump != null && c.suit == trump;
  final bTrump = trump != null && best.suit == trump;
  if (cTrump != bTrump) return cTrump;
  if (cTrump) return c.rank.strength > best.rank.strength;
  if (c.suit != led) return false;
  if (best.suit != led) return true;
  return c.rank.strength > best.rank.strength;
}

/// The final target after any marriage, clamped to 16–28 (RULES.md §8).
int targetFor({required int bid, required int bidder, int? pairClaimedBy}) {
  if (pairClaimedBy == null) return bid;
  final delta = Seats.team(pairClaimedBy) == Seats.team(bidder) ? -4 : 4;
  return (bid + delta).clamp(minBid, maxBid);
}

abstract final class Engine {
  /// Starts a new match. Hand 1 is dealt immediately and the auction begins.
  static MatchState newMatch(
      {required int matchSeed, required int firstDealer}) {
    RangeError.checkValueInInterval(firstDealer, 0, 3, 'firstDealer');
    final empty = MatchState(
      matchSeed: matchSeed,
      handNumber: 0,
      dealer: (firstDealer + 3) % 4, // _startHand moves the deal one seat on.
      deck: const [],
      stateVersion: 0,
      phase: Phase.auction,
      turn: null,
      scores: const [0, 0],
      hands: const [[], [], [], []],
      auction: const [],
      passed: const [false, false, false, false],
      highBid: null,
      highBidder: null,
      auctionHolder: null,
      auctionChallenger: null,
      nextEntrant: 0,
      bidder: null,
      bid: null,
      trumpChoice: null,
      faceDown: null,
      trumpSuit: null,
      trumpRevealed: false,
      revealedTrumpCard: null,
      multiplier: 1,
      doubledBy: null,
      redoubledBy: null,
      trickNumber: 0,
      currentTrick: const [],
      completedTricks: const [],
      cardPoints: const [0, 0],
      mustPlayTrump: false,
      pairClaimedBy: null,
      lastHandResult: null,
      winnerTeam: null,
    );
    final d = empty.toDraft();
    _startHand(d);
    return d.build();
  }

  /// Every move [seat] may make now. Empty if it is not [seat]'s turn.
  /// Never empty for the seat whose turn it is (unless the match is over).
  static List<Move> legalActions(MatchState s, int seat) {
    if (s.phase == Phase.matchEnd || s.turn != seat) return const [];
    switch (s.phase) {
      case Phase.auction:
        // Holder opens at 16+, or may hold (equal) a challenger's bid;
        // the challenger must always bid higher (RULES.md §4).
        final int lowest;
        if (s.highBid == null) {
          lowest = minBid;
        } else if (seat == s.auctionHolder) {
          lowest = s.highBid!;
        } else {
          lowest = s.highBid! + 1;
        }
        return [
          const PassMove(),
          for (var b = lowest; b <= maxBid; b++) BidMove(b),
        ];
      case Phase.trumpSelect:
        return [for (final c in TrumpChoice.values) ChooseTrumpMove(c)];
      case Phase.doubleOpp:
        return const [DoubleMove(), NoDoubleMove()];
      case Phase.doubleBidTeam:
        return const [RedoubleMove(), NoRedoubleMove()];
      case Phase.play:
        return _legalPlay(s, seat);
      case Phase.matchEnd:
        return const [];
    }
  }

  static List<Move> _legalPlay(MatchState s, int seat) {
    final hand = s.hands[seat];
    final moves = <Move>[];

    if (s.trumpRevealed &&
        s.trumpSuit != null && // never with Joker (no trump)
        s.pairClaimedBy == null &&
        hand.contains(Card(Rank.king, s.trumpSuit!)) &&
        hand.contains(Card(Rank.queen, s.trumpSuit!))) {
      moves.add(const ClaimPairMove());
    }

    // After CallReveal: must play a trump if holding one (§7.4).
    if (s.mustPlayTrump) {
      final trumps = hand.where((c) => c.suit == s.trumpSuit).toList();
      final options = trumps.isNotEmpty ? trumps : hand;
      return [...moves, for (final c in options) PlayCardMove(c)];
    }

    final faceDown = seat == s.bidder ? s.faceDown : null;

    // Leading.
    if (s.currentTrick.isEmpty) {
      if (hand.isEmpty && faceDown != null) {
        return [...moves, PlayCardMove(faceDown)]; // forced reveal (§7.5)
      }
      return [...moves, for (final c in hand) PlayCardMove(c)];
    }

    // Following.
    final led = s.currentTrick.first.card.suit;
    final inSuit = hand.where((c) => c.suit == led).toList();
    if (inSuit.isNotEmpty) {
      return [...moves, for (final c in inSuit) PlayCardMove(c)];
    }
    if (faceDown != null && (faceDown.suit == led || hand.isEmpty)) {
      // Forced reveal takes priority over the optional reveal (§7.5).
      return [...moves, PlayCardMove(faceDown)];
    }
    // Cannot follow suit: discard anything, or call for a reveal (§7.3).
    return [
      ...moves,
      for (final c in hand) PlayCardMove(c),
      if (!s.trumpRevealed) const CallRevealMove(),
    ];
  }

  /// Applies [action] if it is valid; otherwise explains why not.
  static ApplyResult apply(MatchState s, GameAction action) {
    if (s.phase == Phase.matchEnd) {
      return const Rejected(RejectCode.matchOver, 'The match has ended.');
    }
    if (action.seat < 0 || action.seat >= Seats.names.length) {
      return Rejected(RejectCode.notYourTurn, 'Invalid seat ${action.seat}.');
    }
    if (action.expectedVersion != s.stateVersion) {
      return Rejected(RejectCode.wrongVersion,
          'Expected version ${action.expectedVersion}, state is at ${s.stateVersion}.');
    }
    if (action.seat != s.turn) {
      return Rejected(RejectCode.notYourTurn,
          'It is ${Seats.names[s.turn!]}\'s turn, not ${Seats.names[action.seat]}\'s.');
    }
    if (!legalActions(s, action.seat).contains(action.move)) {
      return Rejected(
          RejectCode.illegalMove, '${action.move} is not legal now.');
    }

    final d = s.toDraft();
    d.stateVersion++;
    switch (action.move) {
      case BidMove(:final value):
        _onBid(d, action.seat, value);
      case PassMove():
        _onPass(d, action.seat);
      case ChooseTrumpMove(:final choice):
        _onChooseTrump(d, choice);
      case DoubleMove():
        d.multiplier = 2;
        d.doubledBy = action.seat;
        d.phase = Phase.doubleBidTeam;
        d.turn = d.bidder;
      case NoDoubleMove():
        if (action.seat == Seats.next(d.bidder!)) {
          d.turn = (d.bidder! + 3) % 4;
        } else {
          _secondDeal(d);
        }
      case RedoubleMove():
        d.multiplier = 4;
        d.redoubledBy = action.seat;
        _secondDeal(d);
      case NoRedoubleMove():
        if (action.seat == d.bidder) {
          d.turn = Seats.partner(d.bidder!);
        } else {
          _secondDeal(d);
        }
      case PlayCardMove(:final card):
        _onPlayCard(d, action.seat, card);
      case CallRevealMove():
        final faceDown = d.faceDown;
        _reveal(d, by: action.seat, forced: false);
        if (faceDown != null) d.hands[d.bidder!].add(faceDown); // 7th card
        // Caller stays on turn; with Joker there is no trump to play.
        d.mustPlayTrump = d.trumpSuit != null;
      case ClaimPairMove():
        d.pairClaimedBy = action.seat; // player stays on turn
    }
    return Accepted(d.build());
  }

  /// What [seat] is allowed to know (see [SeatView]).
  static SeatView viewFor(MatchState s, int seat) => SeatView.of(s, seat);

  /// Whether the Skip button may be offered (RULES.md §10). Uses only public
  /// information, so it never hints at a hidden trump.
  static bool canSkip(MatchState s) {
    if (s.phase != Phase.play || s.bidder == null) return false;
    final bidTeam = Seats.team(s.bidder!);
    final target = targetFor(
      bid: s.bid!,
      bidder: s.bidder!,
      pairClaimedBy: s.pairClaimedBy,
    );
    if (s.cardPoints[bidTeam] >= target) return true;
    final threshold = pairStillPossible(s) ? 13 : maxBid - target + 1;
    return s.cardPoints[Teams.other(bidTeam)] >= threshold;
  }

  /// Whether a K–Q pair could still be shown, judged from public information
  /// (played cards and, once revealed, the trump).
  static bool pairStillPossible(MatchState s) {
    if (s.pairClaimedBy != null) return false;
    final played = <Card>{
      for (final t in s.completedTricks)
        for (final p in t.cards) p.card,
      for (final p in s.currentTrick) p.card,
    };
    bool kqUnplayed(Suit suit) =>
        !played.contains(Card(Rank.king, suit)) &&
        !played.contains(Card(Rank.queen, suit));
    if (s.trumpRevealed) {
      return s.trumpSuit != null && kqUnplayed(s.trumpSuit!);
    }
    return Suit.values.any(kqUnplayed);
  }

  // ---------------------------------------------------------------- auction

  /// The [i]-th seat to enter the auction (starting at the dealer's right).
  static int _auctionSeat(MatchDraft d, int i) => (d.dealer + 1 + i) % 4;

  /// Brings the next seat in auction order in as challenger (or null).
  static int? _enterNext(MatchDraft d) =>
      d.nextEntrant < 4 ? _auctionSeat(d, d.nextEntrant++) : null;

  static void _onBid(MatchDraft d, int seat, int value) {
    d.auction.add(AuctionCall(seat, value));
    d.highBid = value;
    d.highBidder = seat;
    if (seat == d.auctionHolder) {
      // Opening bid or a hold: the challenger must answer (if any).
      if (d.auctionChallenger == null) {
        _awardContract(d);
      } else {
        d.turn = d.auctionChallenger;
      }
    } else {
      d.turn = d.auctionHolder; // challenger outbid the holder
    }
  }

  static void _onPass(MatchDraft d, int seat) {
    d.auction.add(AuctionCall(seat, null));
    d.passed[seat] = true;
    if (seat == d.auctionHolder) {
      // The challenger becomes holder (the duel winner holds).
      d.auctionHolder = d.auctionChallenger;
      d.auctionChallenger = _enterNext(d);
      if (d.auctionHolder == null) {
        _throwIn(d); // everyone has passed
      } else if (d.highBid == null) {
        d.turn = d.auctionHolder; // new holder must open
      } else if (d.auctionChallenger == null) {
        _awardContract(d);
      } else {
        d.turn = d.auctionChallenger;
      }
    } else {
      // Challenger out; the next seat enters against the holder's bid.
      d.auctionChallenger = _enterNext(d);
      if (d.auctionChallenger == null) {
        _awardContract(d);
      } else {
        d.turn = d.auctionChallenger;
      }
    }
  }

  static void _awardContract(MatchDraft d) {
    d.bidder = d.highBidder;
    d.bid = d.highBid;
    d.phase = Phase.trumpSelect;
    d.turn = d.bidder;
  }

  static void _throwIn(MatchDraft d) {
    d.lastHandResult = HandResult(
      handNumber: d.handNumber,
      thrownIn: true,
      scores: d.scores,
    );
    _startHand(d);
  }

  // ------------------------------------------------------ trump and doubling

  static void _onChooseTrump(MatchDraft d, TrumpChoice choice) {
    d.trumpChoice = choice;
    d.trumpSuit = choice.suit; // null for Joker; 7th card is set at deal 2
    d.phase = Phase.doubleOpp;
    d.turn = Seats.next(d.bidder!);
  }

  static void _secondDeal(MatchDraft d) {
    _deal(d, 16);
    if (d.trumpChoice == TrumpChoice.seventhCard) {
      // The bidder's 7th card = 3rd card of their second batch (RULES.md §3).
      final batch = (d.bidder! - Seats.next(d.dealer) + 4) % 4;
      final seventh = d.deck[16 + batch * 4 + 2];
      d.hands[d.bidder!].remove(seventh);
      d.faceDown = seventh;
      d.trumpSuit = seventh.suit;
    }
    d.phase = Phase.play;
    d.trickNumber = 1;
    d.turn = Seats.next(d.bidder!); // bidder plays last in trick 1 (§7.1)
  }

  // ------------------------------------------------------------------- play

  static void _reveal(MatchDraft d, {required int by, required bool forced}) {
    d.trumpRevealed = true;
    d.revealedBy = by;
    d.revealTrick = d.trickNumber;
    d.revealForced = forced;
    d.revealedTrumpCard = d.faceDown;
    d.faceDown = null;
  }

  static void _onPlayCard(MatchDraft d, int seat, Card card) {
    if (seat == d.bidder && card == d.faceDown) {
      _reveal(d,
          by: seat,
          forced: true); // forced reveal: the card goes straight to the trick
    } else {
      d.hands[seat].remove(card);
    }
    d.mustPlayTrump = false;
    d.currentTrick.add(PlayedCard(seat, card));
    if (d.currentTrick.length < 4) {
      d.turn = Seats.next(seat);
      return;
    }

    final played = [for (final p in d.currentTrick) p.card];
    final winIdx = trickWinnerIndex(
      played,
      activeTrump: d.trumpRevealed ? d.trumpSuit : null,
    );
    final winner = d.currentTrick[winIdx].seat;
    final points = played.fold<int>(0, (s, c) => s + c.points);
    d.cardPoints[Seats.team(winner)] += points;
    d.completedTricks.add(
      CompletedTrick(cards: d.currentTrick, winner: winner, points: points),
    );
    d.currentTrick = [];

    if (d.trickNumber == 8) {
      _scoreHand(d);
    } else {
      d.trickNumber++;
      d.turn = winner;
    }
  }

  // ---------------------------------------------------------------- scoring

  static void _scoreHand(MatchDraft d) {
    final bidder = d.bidder!;
    final team = Seats.team(bidder);
    final target = targetFor(
      bid: d.bid!,
      bidder: bidder,
      pairClaimedBy: d.pairClaimedBy,
    );
    final made = d.cardPoints[team] >= target;
    final change = (made ? 1 : -1) * d.multiplier;
    d.scores[team] += change;

    d.lastHandResult = HandResult(
      handNumber: d.handNumber,
      thrownIn: false,
      bidder: bidder,
      bid: d.bid,
      trumpChoice: d.trumpChoice,
      trumpSuit: d.trumpSuit,
      trumpRevealed: d.trumpRevealed,
      revealedBy: d.revealedBy,
      revealTrick: d.revealTrick,
      revealForced: d.revealForced,
      multiplier: d.multiplier,
      target: target,
      pairClaimedBy: d.pairClaimedBy,
      cardPoints: d.cardPoints,
      scoreChange: change,
      scores: d.scores,
    );

    if (d.scores[team] >= matchWinScore) {
      _endMatch(d, team);
    } else if (d.scores[team] <= -matchWinScore) {
      _endMatch(d, Teams.other(team));
    } else {
      _startHand(d);
    }
  }

  static void _endMatch(MatchDraft d, int winnerTeam) {
    d.phase = Phase.matchEnd;
    d.turn = null;
    d.winnerTeam = winnerTeam;
  }

  // ------------------------------------------------------------ hand set-up

  static void _startHand(MatchDraft d) {
    d.handNumber++;
    d.dealer = Seats.next(d.dealer);
    d.deck = shuffledDeck(d.matchSeed, d.handNumber);
    d.hands = [[], [], [], []];
    d.auction = [];
    d.passed = [false, false, false, false];
    d.highBid = null;
    d.highBidder = null;
    d.nextEntrant = 0;
    d.auctionHolder = _enterNext(d);
    d.auctionChallenger = _enterNext(d);
    d.bidder = null;
    d.bid = null;
    d.trumpChoice = null;
    d.faceDown = null;
    d.trumpSuit = null;
    d.trumpRevealed = false;
    d.revealedTrumpCard = null;
    d.revealedBy = null;
    d.revealTrick = null;
    d.revealForced = false;
    d.multiplier = 1;
    d.doubledBy = null;
    d.redoubledBy = null;
    d.trickNumber = 0;
    d.currentTrick = [];
    d.completedTricks = [];
    d.cardPoints = [0, 0];
    d.mustPlayTrump = false;
    d.pairClaimedBy = null;
    _deal(d, 0);
    d.phase = Phase.auction;
    d.turn = Seats.next(d.dealer);
  }

  /// Deals 16 cards starting at deck index [start]: 4 consecutive cards to
  /// each seat, beginning with the dealer's right (RULES.md §3).
  static void _deal(MatchDraft d, int start) {
    var seat = Seats.next(d.dealer);
    for (var i = 0; i < 4; i++) {
      final from = start + i * 4;
      d.hands[seat].addAll(d.deck.sublist(from, from + 4));
      seat = Seats.next(seat);
    }
  }
}
