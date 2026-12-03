import 'card.dart';

/// Phases in which the match waits for a player. Dealing, scoring and moving
/// to the next hand happen automatically inside the engine.
enum Phase { auction, trumpSelect, doubleOpp, doubleBidTeam, play, matchEnd }

/// The bidder's secret trump choice (RULES.md §5).
enum TrumpChoice {
  spades,
  hearts,
  diamonds,
  clubs,
  joker,
  seventhCard;

  /// The suit for the four suit options; null for Joker and 7th card.
  Suit? get suit => switch (this) {
        TrumpChoice.spades => Suit.spades,
        TrumpChoice.hearts => Suit.hearts,
        TrumpChoice.diamonds => Suit.diamonds,
        TrumpChoice.clubs => Suit.clubs,
        _ => null,
      };
}

class AuctionCall {
  const AuctionCall(this.seat, this.bid);
  final int seat;

  /// `null` means pass.
  final int? bid;
  bool get isPass => bid == null;

  Map<String, Object?> toJson() => {'seat': seat, 'bid': bid};
  factory AuctionCall.fromJson(Map<String, Object?> j) =>
      AuctionCall(j['seat'] as int, j['bid'] as int?);
}

class PlayedCard {
  const PlayedCard(this.seat, this.card);
  final int seat;
  final Card card;

  Map<String, Object?> toJson() => {'seat': seat, 'card': card.code};
  factory PlayedCard.fromJson(Map<String, Object?> j) =>
      PlayedCard(j['seat'] as int, Card.parse(j['card'] as String));
}

class CompletedTrick {
  CompletedTrick({
    required List<PlayedCard> cards,
    required this.winner,
    required this.points,
  }) : cards = List.unmodifiable(cards);

  final List<PlayedCard> cards;
  final int winner;
  final int points;
  int get leader => cards.first.seat;

  Map<String, Object?> toJson() => {
        'cards': [for (final c in cards) c.toJson()],
        'winner': winner,
        'points': points,
      };
  factory CompletedTrick.fromJson(Map<String, Object?> j) => CompletedTrick(
        cards: [
          for (final c in j['cards'] as List)
            PlayedCard.fromJson((c as Map).cast<String, Object?>()),
        ],
        winner: j['winner'] as int,
        points: j['points'] as int,
      );
}

/// Result of the most recent finished hand (RULES.md §9.3).
class HandResult {
  HandResult({
    required this.handNumber,
    required this.thrownIn,
    required List<int> scores,
    this.bidder,
    this.bid,
    this.trumpChoice,
    this.trumpSuit,
    this.trumpRevealed = false,
    this.revealedBy,
    this.revealTrick,
    this.revealForced = false,
    this.multiplier,
    this.target,
    this.pairClaimedBy,
    List<int>? cardPoints,
    this.scoreChange,
  })  : scores = List.unmodifiable(scores),
        cardPoints = cardPoints == null ? null : List.unmodifiable(cardPoints);

  final int handNumber;
  final bool thrownIn;
  final int? bidder;
  final int? bid;
  final TrumpChoice? trumpChoice;

  /// The trump suit of the hand; null for Joker (no trump) and thrown-in hands.
  final Suit? trumpSuit;

  /// Whether trump was revealed during the hand.
  final bool trumpRevealed;

  /// Seat that revealed trump (the caller, or the bidder for a forced
  /// 7th-card play); null if trump was never revealed.
  final int? revealedBy;

  /// Trick in which trump was revealed; null if it was never revealed or
  /// the result was saved before the reveal trick was recorded.
  final int? revealTrick;

  /// True when trump was revealed by the bidder's forced 7th-card play
  /// (RULES.md §7.5) rather than by a call. False for older saves.
  final bool revealForced;
  final int? multiplier;
  final int? target;

  /// Seat that claimed the marriage, if any.
  final int? pairClaimedBy;

  /// Card points per team (`[NS, EW]`).
  final List<int>? cardPoints;

  /// Change to the bidding team's score.
  final int? scoreChange;

  /// Scores after this hand (`[NS, EW]`).
  final List<int> scores;

  Map<String, Object?> toJson() => {
        'handNumber': handNumber,
        'thrownIn': thrownIn,
        'bidder': bidder,
        'bid': bid,
        'trumpChoice': trumpChoice?.name,
        'trumpSuit': trumpSuit?.code,
        'trumpRevealed': trumpRevealed,
        'revealedBy': revealedBy,
        'revealTrick': revealTrick,
        'revealForced': revealForced,
        'multiplier': multiplier,
        'target': target,
        'pairClaimedBy': pairClaimedBy,
        'cardPoints': cardPoints,
        'scoreChange': scoreChange,
        'scores': scores,
      };

  /// The trump keys are optional: older saves without them still load
  /// (the suit then falls back to the choice's suit, if any).
  factory HandResult.fromJson(Map<String, Object?> j) {
    final choice = j['trumpChoice'] == null
        ? null
        : TrumpChoice.values.byName(j['trumpChoice'] as String);
    return HandResult(
      handNumber: j['handNumber'] as int,
      thrownIn: j['thrownIn'] as bool,
      bidder: j['bidder'] as int?,
      bid: j['bid'] as int?,
      trumpChoice: choice,
      trumpSuit: j['trumpSuit'] == null
          ? choice?.suit
          : Suit.fromCode(j['trumpSuit'] as String),
      trumpRevealed: j['trumpRevealed'] as bool? ?? false,
      revealedBy: j['revealedBy'] as int?,
      revealTrick: j['revealTrick'] as int?,
      revealForced: j['revealForced'] as bool? ?? false,
      multiplier: j['multiplier'] as int?,
      target: j['target'] as int?,
      pairClaimedBy: j['pairClaimedBy'] as int?,
      cardPoints: (j['cardPoints'] as List?)?.cast<int>(),
      scoreChange: j['scoreChange'] as int?,
      scores: (j['scores'] as List).cast<int>(),
    );
  }
}

/// The full, authoritative state of a match. Immutable; the engine produces
/// a new state for every accepted action. Never send this to a client — use
/// `Engine.viewFor` instead.
class MatchState {
  MatchState({
    required this.matchSeed,
    required this.handNumber,
    required this.dealer,
    required List<Card> deck,
    required this.stateVersion,
    required this.phase,
    required this.turn,
    required List<int> scores,
    required List<List<Card>> hands,
    required List<AuctionCall> auction,
    required List<bool> passed,
    required this.highBid,
    required this.highBidder,
    required this.auctionHolder,
    required this.auctionChallenger,
    required this.nextEntrant,
    required this.bidder,
    required this.bid,
    required this.trumpChoice,
    required this.faceDown,
    required this.trumpSuit,
    required this.trumpRevealed,
    required this.revealedTrumpCard,
    this.revealedBy,
    this.revealTrick,
    this.revealForced = false,
    required this.multiplier,
    required this.doubledBy,
    required this.redoubledBy,
    required this.trickNumber,
    required List<PlayedCard> currentTrick,
    required List<CompletedTrick> completedTricks,
    required List<int> cardPoints,
    required this.mustPlayTrump,
    required this.pairClaimedBy,
    required this.lastHandResult,
    required this.winnerTeam,
  })  : deck = List.unmodifiable(deck),
        scores = List.unmodifiable(scores),
        hands = List.unmodifiable(
            [for (final h in hands) List<Card>.unmodifiable(h)]),
        auction = List.unmodifiable(auction),
        passed = List.unmodifiable(passed),
        currentTrick = List.unmodifiable(currentTrick),
        completedTricks = List.unmodifiable(completedTricks),
        cardPoints = List.unmodifiable(cardPoints);

  /// Secret: the deck can be rebuilt from it. Never sent to clients.
  final int matchSeed;
  final int handNumber;
  final int dealer;

  /// The actual shuffled deck of the current hand (RULES.md §3).
  final List<Card> deck;

  /// Increases by 1 for every accepted action.
  final int stateVersion;
  final Phase phase;

  /// Seat that must act next; `null` once the match has ended.
  final int? turn;

  /// Team scores `[NS, EW]`.
  final List<int> scores;

  /// Cards in each seat's hand. The bidder's face-down card is NOT in the
  /// hand while trump is hidden (it is in [faceDown]).
  final List<List<Card>> hands;

  final List<AuctionCall> auction;
  final List<bool> passed;
  final int? highBid;
  final int? highBidder;

  /// The two players currently bidding (RULES.md §4).
  final int? auctionHolder;
  final int? auctionChallenger;

  /// How many seats (in auction order) have entered the auction so far.
  final int nextEntrant;

  /// Contract (set once the auction ends).
  final int? bidder;
  final int? bid;

  /// The bidder's secret choice. Hidden from other seats until revealed.
  final TrumpChoice? trumpChoice;

  /// With 7th card only: the bidder's face-down 7th card while trump is hidden.
  final Card? faceDown;

  /// Null for Joker (no trump), and for 7th card until the second deal.
  final Suit? trumpSuit;
  final bool trumpRevealed;

  /// Public once trump is revealed.
  final Card? revealedTrumpCard;

  /// Seat that revealed trump: the seat that called for it, or the bidder
  /// when the 7th card was played. Null until trump is revealed.
  final int? revealedBy;

  /// The trick (1-based) in which trump was revealed; null until revealed.
  final int? revealTrick;

  /// True when trump was revealed by playing the bidder's face-down 7th card
  /// (RULES.md §7.5) rather than by a call.
  final bool revealForced;

  final int multiplier;
  final int? doubledBy;
  final int? redoubledBy;

  /// 1–8 during play.
  final int trickNumber;
  final List<PlayedCard> currentTrick;
  final List<CompletedTrick> completedTricks;

  /// Card points won so far this hand, per team `[NS, EW]`.
  final List<int> cardPoints;

  /// Set after `CallReveal`: the seat on turn must play a trump if it holds one.
  final bool mustPlayTrump;
  final int? pairClaimedBy;
  final HandResult? lastHandResult;

  /// Winning team once [phase] is [Phase.matchEnd].
  final int? winnerTeam;

  MatchDraft toDraft() => MatchDraft._from(this);

  Map<String, Object?> toJson() => {
        'format': 2,
        'matchSeed': matchSeed,
        'handNumber': handNumber,
        'dealer': dealer,
        'deck': [for (final c in deck) c.code],
        'stateVersion': stateVersion,
        'phase': phase.name,
        'turn': turn,
        'scores': scores,
        'hands': [
          for (final h in hands) [for (final c in h) c.code],
        ],
        'auction': [for (final a in auction) a.toJson()],
        'passed': passed,
        'highBid': highBid,
        'highBidder': highBidder,
        'auctionHolder': auctionHolder,
        'auctionChallenger': auctionChallenger,
        'nextEntrant': nextEntrant,
        'bidder': bidder,
        'bid': bid,
        'trumpChoice': trumpChoice?.name,
        'faceDown': faceDown?.code,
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

  factory MatchState.fromJson(Map<String, Object?> j) {
    List<Card> cardList(Object? v) =>
        [for (final c in v as List) Card.parse(c as String)];
    Map<String, Object?> obj(Object? v) => (v as Map).cast<String, Object?>();
    final format = j['format'];
    if (format != 2) throw FormatException('Unsupported state format: $format');
    return MatchState(
      matchSeed: j['matchSeed'] as int,
      handNumber: j['handNumber'] as int,
      dealer: j['dealer'] as int,
      deck: cardList(j['deck']),
      stateVersion: j['stateVersion'] as int,
      phase: Phase.values.byName(j['phase'] as String),
      turn: j['turn'] as int?,
      scores: (j['scores'] as List).cast<int>(),
      hands: [for (final h in j['hands'] as List) cardList(h)],
      auction: [
        for (final a in j['auction'] as List) AuctionCall.fromJson(obj(a))
      ],
      passed: (j['passed'] as List).cast<bool>(),
      highBid: j['highBid'] as int?,
      highBidder: j['highBidder'] as int?,
      auctionHolder: j['auctionHolder'] as int?,
      auctionChallenger: j['auctionChallenger'] as int?,
      nextEntrant: j['nextEntrant'] as int,
      bidder: j['bidder'] as int?,
      bid: j['bid'] as int?,
      trumpChoice: j['trumpChoice'] == null
          ? null
          : TrumpChoice.values.byName(j['trumpChoice'] as String),
      faceDown:
          j['faceDown'] == null ? null : Card.parse(j['faceDown'] as String),
      trumpSuit: j['trumpSuit'] == null
          ? null
          : Suit.fromCode(j['trumpSuit'] as String),
      trumpRevealed: j['trumpRevealed'] as bool,
      revealedTrumpCard: j['revealedTrumpCard'] == null
          ? null
          : Card.parse(j['revealedTrumpCard'] as String),
      // Optional keys (added without a format bump): older saves still load.
      revealedBy: j['revealedBy'] as int?,
      revealTrick: j['revealTrick'] as int?,
      revealForced: j['revealForced'] as bool? ?? false,
      multiplier: j['multiplier'] as int,
      doubledBy: j['doubledBy'] as int?,
      redoubledBy: j['redoubledBy'] as int?,
      trickNumber: j['trickNumber'] as int,
      currentTrick: [
        for (final p in j['currentTrick'] as List) PlayedCard.fromJson(obj(p))
      ],
      completedTricks: [
        for (final t in j['completedTricks'] as List)
          CompletedTrick.fromJson(obj(t)),
      ],
      cardPoints: (j['cardPoints'] as List).cast<int>(),
      mustPlayTrump: j['mustPlayTrump'] as bool,
      pairClaimedBy: j['pairClaimedBy'] as int?,
      lastHandResult: j['lastHandResult'] == null
          ? null
          : HandResult.fromJson(obj(j['lastHandResult'])),
      winnerTeam: j['winnerTeam'] as int?,
    );
  }
}

/// Mutable working copy used by the engine (and by tests to set up
/// positions). Call [build] to get an immutable [MatchState].
class MatchDraft {
  MatchDraft._from(MatchState s)
      : matchSeed = s.matchSeed,
        handNumber = s.handNumber,
        dealer = s.dealer,
        deck = List.of(s.deck),
        stateVersion = s.stateVersion,
        phase = s.phase,
        turn = s.turn,
        scores = List.of(s.scores),
        hands = [for (final h in s.hands) List.of(h)],
        auction = List.of(s.auction),
        passed = List.of(s.passed),
        highBid = s.highBid,
        highBidder = s.highBidder,
        auctionHolder = s.auctionHolder,
        auctionChallenger = s.auctionChallenger,
        nextEntrant = s.nextEntrant,
        bidder = s.bidder,
        bid = s.bid,
        trumpChoice = s.trumpChoice,
        faceDown = s.faceDown,
        trumpSuit = s.trumpSuit,
        trumpRevealed = s.trumpRevealed,
        revealedTrumpCard = s.revealedTrumpCard,
        revealedBy = s.revealedBy,
        revealTrick = s.revealTrick,
        revealForced = s.revealForced,
        multiplier = s.multiplier,
        doubledBy = s.doubledBy,
        redoubledBy = s.redoubledBy,
        trickNumber = s.trickNumber,
        currentTrick = List.of(s.currentTrick),
        completedTricks = List.of(s.completedTricks),
        cardPoints = List.of(s.cardPoints),
        mustPlayTrump = s.mustPlayTrump,
        pairClaimedBy = s.pairClaimedBy,
        lastHandResult = s.lastHandResult,
        winnerTeam = s.winnerTeam;

  int matchSeed;
  int handNumber;
  int dealer;
  List<Card> deck;
  int stateVersion;
  Phase phase;
  int? turn;
  List<int> scores;
  List<List<Card>> hands;
  List<AuctionCall> auction;
  List<bool> passed;
  int? highBid;
  int? highBidder;
  int? auctionHolder;
  int? auctionChallenger;
  int nextEntrant;
  int? bidder;
  int? bid;
  TrumpChoice? trumpChoice;
  Card? faceDown;
  Suit? trumpSuit;
  bool trumpRevealed;
  Card? revealedTrumpCard;
  int? revealedBy;
  int? revealTrick;
  bool revealForced;
  int multiplier;
  int? doubledBy;
  int? redoubledBy;
  int trickNumber;
  List<PlayedCard> currentTrick;
  List<CompletedTrick> completedTricks;
  List<int> cardPoints;
  bool mustPlayTrump;
  int? pairClaimedBy;
  HandResult? lastHandResult;
  int? winnerTeam;

  MatchState build() => MatchState(
        matchSeed: matchSeed,
        handNumber: handNumber,
        dealer: dealer,
        deck: deck,
        stateVersion: stateVersion,
        phase: phase,
        turn: turn,
        scores: scores,
        hands: hands,
        auction: auction,
        passed: passed,
        highBid: highBid,
        highBidder: highBidder,
        auctionHolder: auctionHolder,
        auctionChallenger: auctionChallenger,
        nextEntrant: nextEntrant,
        bidder: bidder,
        bid: bid,
        trumpChoice: trumpChoice,
        faceDown: faceDown,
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
}
