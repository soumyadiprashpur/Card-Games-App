import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

const S = Seats.south, E = Seats.east, N = Seats.north, W = Seats.west;

Card c(String code) => Card.parse(code);

/// Applies [move] for [seat] and expects it to be accepted.
MatchState act(MatchState s, int seat, Move move) {
  final r = Engine.apply(
    s,
    GameAction(
      seat: seat,
      move: move,
      actionId: 'test-${s.stateVersion}',
      expectedVersion: s.stateVersion,
    ),
  );
  if (r is Rejected) fail('Expected $move by ${Seats.names[seat]} to be accepted: $r');
  return (r as Accepted).state;
}

/// Applies [move] for [seat] and expects it to be rejected.
Rejected reject(MatchState s, int seat, Move move, [RejectCode? code]) {
  final r = Engine.apply(
    s,
    GameAction(
      seat: seat,
      move: move,
      actionId: 'test-reject',
      expectedVersion: s.stateVersion,
    ),
  );
  if (r is Accepted) fail('Expected $move by ${Seats.names[seat]} to be rejected');
  final rej = r as Rejected;
  if (code != null) expect(rej.code, code, reason: rej.reason);
  return rej;
}

MatchState bid(MatchState s, int seat, int value) => act(s, seat, BidMove(value));
MatchState pass(MatchState s, int seat) => act(s, seat, const PassMove());
MatchState play(MatchState s, int seat, String card) => act(s, seat, PlayCardMove(c(card)));

/// A fresh match, dealer S (so E bids first).
MatchState freshMatch({int seed = 1, int dealer = S}) =>
    Engine.newMatch(matchSeed: seed, firstDealer: dealer);

/// Builds a play-phase position directly (RULES.md §11 "position" examples).
///
/// [choice] is the bidder's trump choice. For a suit or Joker, trump is
/// hidden unless [revealed]. For 7th card, give [faceDown] while hidden or
/// [revealedCard] once revealed.
MatchState playPosition({
  required int bidder,
  required int bid,
  required TrumpChoice choice,
  required Map<int, String> hands,
  required int turn,
  bool revealed = false,
  String? faceDown,
  String? revealedCard,
  List<(int, String)> trick = const [],
  int trickNumber = 3,
  List<int> cardPoints = const [0, 0],
  List<int> scores = const [0, 0],
  int multiplier = 1,
  int handNumber = 1,
  int dealer = S,
  List<List<(int, String)>> completed = const [],
}) {
  final seventh = choice == TrumpChoice.seventhCard;
  if (seventh) {
    assert((faceDown == null) != (revealedCard == null),
        '7th card: give exactly one of faceDown or revealedCard.');
  }
  final Suit? suit = seventh
      ? c(faceDown ?? revealedCard!).suit
      : choice.suit;
  final d = freshMatch(dealer: dealer).toDraft()
    ..handNumber = handNumber
    ..dealer = dealer
    ..phase = Phase.play
    ..bidder = bidder
    ..bid = bid
    ..highBidder = bidder
    ..highBid = bid
    ..auctionHolder = null
    ..auctionChallenger = null
    ..nextEntrant = 4
    ..trumpChoice = choice
    ..trumpSuit = suit
    ..faceDown = faceDown == null ? null : c(faceDown)
    ..trumpRevealed = seventh ? revealedCard != null : revealed
    ..revealedTrumpCard = revealedCard == null ? null : c(revealedCard)
    ..completedTricks = [
      for (final t in completed)
        CompletedTrick(
          cards: [for (final (seat, card) in t) PlayedCard(seat, c(card))],
          winner: t.first.$1,
          points: 0,
        ),
    ]
    ..hands = [for (var s = 0; s < 4; s++) cards(hands[s] ?? '')]
    ..turn = turn
    ..trickNumber = trickNumber
    ..currentTrick = [for (final (seat, card) in trick) PlayedCard(seat, c(card))]
    ..cardPoints = List.of(cardPoints)
    ..scores = List.of(scores)
    ..multiplier = multiplier;
  return d.build();
}

/// Card moves that are legal for [seat], as codes.
List<String> legalCards(MatchState s, int seat) => [
      for (final m in Engine.legalActions(s, seat))
        if (m is PlayCardMove) m.card.code,
    ];
