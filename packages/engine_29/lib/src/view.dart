import 'card.dart';
import 'engine.dart' show trickWinnerIndex;
import 'state.dart';


/// Everything one seat is allowed to know. Bots receive only this, and in
/// online play this (plus legal actions and the version) is all a client
/// ever receives.
///
/// Hidden from this seat: other seats' hand cards, the deck, the match seed,
/// and (unless this seat is the bidder) the trump choice, trump suit and
/// face-down card before the reveal. The auction's holder/challenger are
/// public. Public: played cards, bids, doubling, scores, and the
/// trump card once revealed — even while it is still in the bidder's hand.
class SeatView {
  SeatView._({
    required this.seat,
    required this.stateVersion,
    required this.phase,
    required this.handNumber,
    required this.dealer,
    required this.turn,
    required this.scores,
    required this.myHand,
    required this.handCounts,
    required this.auction,
    required this.passed,
    required this.highBid,
    required this.highBidder,
    required this.auctionHolder,
    required this.auctionChallenger,
    required this.bidder,
    required this.bid,
    required this.trumpChoice,
    required this.hasFaceDownCard,
    required this.myFaceDownCard,
    required this.trumpSuit,
    required this.trumpRevealed,
    required this.revealedTrumpCard,
    required this.revealedBy,
    required this.revealTrick,
    required this.revealForced,
    required this.multiplier,
    required this.doubledBy,
    required this.redoubledBy,
    required this.trickNumber,
    required this.currentTrick,
    required this.completedTricks,
    required this.cardPoints,
    required this.mustPlayTrump,
    required this.pairClaimedBy,
    required this.lastHandResult,
    required this.winnerTeam,
  });

  factory SeatView.of(MatchState s, int seat) {
    final isBidder = seat == s.bidder;
    return SeatView._(
      seat: seat,
      stateVersion: s.stateVersion,
      phase: s.phase,
      handNumber: s.handNumber,
      dealer: s.dealer,
      turn: s.turn,
      scores: s.scores,
      myHand: s.hands[seat],
      handCounts: List.unmodifiable([
        for (var other = 0; other < s.hands.length; other++)
          s.hands[other].length +
              (!isBidder && other == s.bidder && s.faceDown != null ? 1 : 0),
      ]),
      auction: s.auction,
      passed: s.passed,
      highBid: s.highBid,
      highBidder: s.highBidder,
      auctionHolder: s.auctionHolder,
      auctionChallenger: s.auctionChallenger,
      bidder: s.bidder,
      bid: s.bid,
      trumpChoice: (isBidder || s.trumpRevealed) ? s.trumpChoice : null,
      hasFaceDownCard: isBidder && s.faceDown != null,
      myFaceDownCard: isBidder ? s.faceDown : null,
      trumpSuit: (isBidder || s.trumpRevealed) ? s.trumpSuit : null,
      trumpRevealed: s.trumpRevealed,
      revealedTrumpCard: s.revealedTrumpCard,
      // Public once trump has been revealed; masked before that in case a
      // state ever carries them early.
      revealedBy: s.trumpRevealed ? s.revealedBy : null,
      revealTrick: s.trumpRevealed ? s.revealTrick : null,
      revealForced: s.trumpRevealed && s.revealForced,
      multiplier: s.multiplier,
      doubledBy: s.doubledBy,
      redoubledBy: s.redoubledBy,
      trickNumber: s.trickNumber,
      currentTrick: s.currentTrick,
      completedTricks: s.completedTricks,
      cardPoints: s.cardPoints,
      mustPlayTrump: s.turn == seat && s.mustPlayTrump,
      pairClaimedBy: s.pairClaimedBy,
      lastHandResult: s.lastHandResult,
      winnerTeam: s.winnerTeam,
    );
  }

  final int seat;
  final int stateVersion;
  final Phase phase;
  final int handNumber;
  final int dealer;
  final int? turn;
  final List<int> scores;
  final List<Card> myHand;

  /// Cards held by each seat. Other seats count a hidden seventh card in the
  /// bidder's total so they cannot tell which trump option was chosen.
  final List<int> handCounts;
  final List<AuctionCall> auction;
  final List<bool> passed;
  final int? highBid;
  final int? highBidder;

  /// The two players currently duelling in the auction (public).
  final int? auctionHolder;
  final int? auctionChallenger;
  final int? bidder;
  final int? bid;

  /// The bidder's choice: known only to the bidder until trump is revealed.
  final TrumpChoice? trumpChoice;

  /// Only the bidder can see whether a seventh card was set aside before its
  /// reveal, and only they see its identity in [myFaceDownCard].
  final bool hasFaceDownCard;
  final Card? myFaceDownCard;

  /// Known only to the bidder until trump is revealed.
  final Suit? trumpSuit;
  final bool trumpRevealed;
  final Card? revealedTrumpCard;

  /// Seat that revealed trump (null until revealed). Public.
  final int? revealedBy;

  /// Trick (1-based) in which trump was revealed (null until revealed).
  final int? revealTrick;

  /// True when the reveal was the bidder's forced 7th-card play.
  final bool revealForced;
  final int multiplier;
  final int? doubledBy;
  final int? redoubledBy;
  final int trickNumber;
  final List<PlayedCard> currentTrick;
  final List<CompletedTrick> completedTricks;
  final List<int> cardPoints;

  /// True if this seat is on turn and must play a trump if it holds one.
  final bool mustPlayTrump;
  final int? pairClaimedBy;
  final HandResult? lastHandResult;
  final int? winnerTeam;

  /// Rebuilds a view from [toJson] output (e.g. a client receiving it from
  /// the server). Throws a [FormatException] or [TypeError] on bad input.
  factory SeatView.fromJson(Map<String, Object?> j) {
    Map<String, Object?> obj(Object? v) => (v as Map).cast<String, Object?>();
    Card? card(Object? v) => v == null ? null : Card.parse(v as String);
    List<int> ints(Object? v) => List.unmodifiable((v as List).cast<int>());
    return SeatView._(
      seat: j['seat'] as int,
      stateVersion: j['stateVersion'] as int,
      phase: Phase.values.byName(j['phase'] as String),
      handNumber: j['handNumber'] as int,
      dealer: j['dealer'] as int,
      turn: j['turn'] as int?,
      scores: ints(j['scores']),
      myHand: List.unmodifiable(
          [for (final c in j['myHand'] as List) Card.parse(c as String)]),
      handCounts: ints(j['handCounts']),
      auction: List.unmodifiable(
          [for (final a in j['auction'] as List) AuctionCall.fromJson(obj(a))]),
      passed: List.unmodifiable((j['passed'] as List).cast<bool>()),
      highBid: j['highBid'] as int?,
      highBidder: j['highBidder'] as int?,
      auctionHolder: j['auctionHolder'] as int?,
      auctionChallenger: j['auctionChallenger'] as int?,
      bidder: j['bidder'] as int?,
      bid: j['bid'] as int?,
      trumpChoice: j['trumpChoice'] == null
          ? null
          : TrumpChoice.values.byName(j['trumpChoice'] as String),
      hasFaceDownCard: j['hasFaceDownCard'] as bool,
      myFaceDownCard: card(j['myFaceDownCard']),
      trumpSuit: j['trumpSuit'] == null
          ? null
          : Suit.fromCode(j['trumpSuit'] as String),
      trumpRevealed: j['trumpRevealed'] as bool,
      revealedTrumpCard: card(j['revealedTrumpCard']),
      revealedBy: j['revealedBy'] as int?,
      revealTrick: j['revealTrick'] as int?,
      revealForced: j['revealForced'] as bool? ?? false,
      multiplier: j['multiplier'] as int,
      doubledBy: j['doubledBy'] as int?,
      redoubledBy: j['redoubledBy'] as int?,
      trickNumber: j['trickNumber'] as int,
      currentTrick: List.unmodifiable([
        for (final p in j['currentTrick'] as List) PlayedCard.fromJson(obj(p))
      ]),
      completedTricks: List.unmodifiable([
        for (final t in j['completedTricks'] as List)
          CompletedTrick.fromJson(obj(t))
      ]),
      cardPoints: ints(j['cardPoints']),
      mustPlayTrump: j['mustPlayTrump'] as bool,
      pairClaimedBy: j['pairClaimedBy'] as int?,
      lastHandResult: j['lastHandResult'] == null
          ? null
          : HandResult.fromJson(obj(j['lastHandResult'])),
      winnerTeam: j['winnerTeam'] as int?,
    );
  }

  /// The view to draw while a just-completed trick is collected, built only
  /// from views (an online client never has the full state).
  ///
  /// [prev] is this seat's view before the 4th card of a trick was played
  /// (its `currentTrick` has 3 cards), [next] the view after it, and [last]
  /// the 4th card. When the engine dealt the next hand as part of scoring,
  /// the finished trick is recreated from [prev] plus
  /// `next.lastHandResult` (winner, points and a forced 7th-card reveal).
  ///
  /// Equal (by [toJson]) to `Engine.viewFor(trickCollectionState(before,
  /// after, last.seat, last.card), seat)`, which is what the offline game
  /// shows, so both animate the same way.
  factory SeatView.presentCompletedTrick(
      SeatView prev, SeatView next, PlayedCard last) {
    if (prev.handNumber == next.handNumber) {
      return next.phase == Phase.play ? next : next._withPhase(Phase.play);
    }
    final result = next.lastHandResult!;
    final cards = [...prev.currentTrick, last];
    final trump = result.trumpRevealed ? result.trumpSuit : null;
    final winner = cards[trickWinnerIndex(
            [for (final play in cards) play.card],
            activeTrump: trump)]
        .seat;
    final forced = !prev.trumpRevealed && result.trumpRevealed;
    final revealed = result.trumpRevealed;
    final isBidder = prev.seat == prev.bidder;
    // Known to this seat before, or public now.
    final knew = isBidder || prev.trumpRevealed;
    return SeatView._(
      seat: prev.seat,
      stateVersion: next.stateVersion,
      phase: prev.phase,
      handNumber: prev.handNumber,
      dealer: prev.dealer,
      turn: null,
      scores: prev.scores,
      myHand: const [],
      // Every hand is empty (this was the last trick: only [last.seat] still
      // held a card); other seats still count a 7th card left face down.
      handCounts: List.unmodifiable([
        for (var other = 0; other < prev.handCounts.length; other++)
          forced ? 0 : prev.handCounts[other] - (other == last.seat ? 1 : 0),
      ]),
      auction: prev.auction,
      passed: prev.passed,
      highBid: prev.highBid,
      highBidder: prev.highBidder,
      auctionHolder: prev.auctionHolder,
      auctionChallenger: prev.auctionChallenger,
      bidder: prev.bidder,
      bid: prev.bid,
      trumpChoice: knew
          ? prev.trumpChoice
          : (revealed ? result.trumpChoice : null),
      hasFaceDownCard: prev.hasFaceDownCard && !forced,
      myFaceDownCard: forced ? null : prev.myFaceDownCard,
      trumpSuit:
          knew ? prev.trumpSuit : (revealed ? result.trumpSuit : null),
      trumpRevealed: revealed,
      revealedTrumpCard: forced ? last.card : prev.revealedTrumpCard,
      revealedBy: forced ? last.seat : prev.revealedBy,
      revealTrick: forced ? prev.trickNumber : prev.revealTrick,
      revealForced: forced || prev.revealForced,
      multiplier: prev.multiplier,
      doubledBy: prev.doubledBy,
      redoubledBy: prev.redoubledBy,
      trickNumber: prev.trickNumber,
      currentTrick: const [],
      completedTricks: List.unmodifiable([
        ...prev.completedTricks,
        CompletedTrick(
          cards: cards,
          winner: winner,
          points: cards.fold(0, (sum, play) => sum + play.card.points),
        ),
      ]),
      cardPoints: result.cardPoints!,
      mustPlayTrump: false,
      pairClaimedBy: prev.pairClaimedBy,
      lastHandResult: prev.lastHandResult,
      winnerTeam: prev.winnerTeam,
    );
  }

  SeatView _withPhase(Phase phase) => SeatView._(
        seat: seat,
        stateVersion: stateVersion,
        phase: phase,
        handNumber: handNumber,
        dealer: dealer,
        turn: turn,
        scores: scores,
        myHand: myHand,
        handCounts: handCounts,
        auction: auction,
        passed: passed,
        highBid: highBid,
        highBidder: highBidder,
        auctionHolder: auctionHolder,
        auctionChallenger: auctionChallenger,
        bidder: bidder,
        bid: bid,
        trumpChoice: trumpChoice,
        hasFaceDownCard: hasFaceDownCard,
        myFaceDownCard: myFaceDownCard,
        trumpSuit: trumpSuit,
        trumpRevealed: trumpRevealed,
        revealedTrumpCard: revealedTrumpCard,
        revealedBy: revealedBy,
        revealTrick: revealTrick,
        revealForced: revealForced,
        multiplier: multiplier,
        doubledBy: doubledBy,
        redoubledBy: redoubledBy,
        trickNumber: trickNumber,
        currentTrick: currentTrick,
        completedTricks: completedTricks,
        cardPoints: cardPoints,
        mustPlayTrump: mustPlayTrump,
        pairClaimedBy: pairClaimedBy,
        lastHandResult: lastHandResult,
        winnerTeam: winnerTeam,
      );

  Map<String, Object?> toJson() => {
        'seat': seat,
        'stateVersion': stateVersion,
        'phase': phase.name,
        'handNumber': handNumber,
        'dealer': dealer,
        'turn': turn,
        'scores': scores,
        'myHand': [for (final c in myHand) c.code],
        'handCounts': handCounts,
        'auction': [for (final a in auction) a.toJson()],
        'passed': passed,
        'highBid': highBid,
        'highBidder': highBidder,
        'auctionHolder': auctionHolder,
        'auctionChallenger': auctionChallenger,
        'bidder': bidder,
        'bid': bid,
        'trumpChoice': trumpChoice?.name,
        'hasFaceDownCard': hasFaceDownCard,
        'myFaceDownCard': myFaceDownCard?.code,
        'trumpSuit': trumpSuit?.code,
        'trumpRevealed': trumpRevealed,
        'revealedTrumpCard': revealedTrumpCard?.code,
        'revealedBy': revealedBy,
        'revealTrick': revealTrick,
        'revealForced': revealForced,
        'multiplier': multiplier,
        'doubledBy': doubledBy,
        'redoubledBy': redoubledBy,
        'trickNumber': trickNumber,
        'currentTrick': [for (final p in currentTrick) p.toJson()],
        'completedTricks': [for (final t in completedTricks) t.toJson()],
        'cardPoints': cardPoints,
        'mustPlayTrump': mustPlayTrump,
        'pairClaimedBy': pairClaimedBy,
        'lastHandResult': lastHandResult?.toJson(),
        'winnerTeam': winnerTeam,
      };
}
