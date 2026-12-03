// Golden tests: one per worked example in docs/RULES.md §11 (ruleset v2.0).
import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

import 'helpers.dart';

MatchState choose(MatchState s, TrumpChoice choice) =>
    act(s, s.bidder!, ChooseTrumpMove(choice));

/// Dealer S: E Pass, N 16, W Pass, S Pass -> contract N 16 (example A2).
MatchState contractN16() {
  var s = freshMatch();
  s = pass(s, E);
  s = bid(s, N, 16);
  s = pass(s, W);
  s = pass(s, S);
  return s;
}

void main() {
  group('11.1 Auction (duel with hold)', () {
    test('A1 all four pass: thrown in, deal passes to E, N acts first', () {
      var s = freshMatch();
      expect(s.turn, E);
      s = pass(s, E);
      s = pass(s, N);
      s = pass(s, W);
      s = pass(s, S);
      expect(s.scores, [0, 0]);
      expect(s.lastHandResult!.thrownIn, isTrue);
      expect(s.lastHandResult!.handNumber, 1);
      expect(s.handNumber, 2);
      expect(s.dealer, E);
      expect(s.turn, N);
      expect(s.auctionHolder, N);
      expect(s.auctionChallenger, W);
    });

    test('A2 holder passes before any bid -> contract N 16', () {
      var s = freshMatch();
      s = pass(s, E);
      expect(s.auctionHolder, N);
      expect(s.auctionChallenger, W);
      expect(s.turn, N, reason: 'the new holder must open');
      s = bid(s, N, 16);
      s = pass(s, W);
      expect(s.auctionChallenger, S);
      s = pass(s, S);
      expect(s.bidder, N);
      expect(s.bid, 16);
      expect(s.phase, Phase.trumpSelect);
    });

    test('A3 your example: S 16, E 17, S holds 17, E 18, S passes ... -> E 19', () {
      var s = freshMatch(dealer: W);
      final turns = <int>[];
      MatchState step(MatchState st, int seat, Move m) {
        expect(st.turn, seat);
        turns.add(seat);
        return act(st, seat, m);
      }

      s = step(s, S, const BidMove(16));
      s = step(s, E, const BidMove(17));
      expect(Engine.legalActions(s, S), contains(const BidMove(17)),
          reason: 'holder may hold (equal)');
      s = step(s, S, const BidMove(17)); // hold
      expect(Engine.legalActions(s, E), isNot(contains(const BidMove(17))),
          reason: 'challenger must bid higher');
      s = step(s, E, const BidMove(18));
      s = step(s, S, const PassMove());
      expect(s.auctionHolder, E);
      expect(s.auctionChallenger, N);
      s = step(s, N, const BidMove(19));
      s = step(s, E, const BidMove(19)); // hold
      s = step(s, N, const PassMove());
      expect(s.auctionChallenger, W);
      s = step(s, W, const PassMove());
      expect(turns, [S, E, S, E, S, N, E, N, W]);
      expect(s.bidder, E);
      expect(s.bid, 19);
      expect(s.phase, Phase.trumpSelect);
    });

    test('A4 the duel winner holds against the next seat -> W 19', () {
      var s = freshMatch(dealer: W);
      s = pass(s, S);
      expect(s.auctionHolder, E);
      s = bid(s, E, 16);
      s = bid(s, N, 17);
      s = pass(s, E);
      expect(s.auctionHolder, N, reason: 'duel winner becomes holder');
      expect(s.auctionChallenger, W);
      s = bid(s, W, 18);
      s = bid(s, N, 18); // N holds
      s = bid(s, W, 19);
      s = pass(s, N);
      expect(s.bidder, W);
      expect(s.bid, 19);
    });

    test('A5 bids of 28: holder holds 28; challengers can only pass', () {
      var s = freshMatch(dealer: W);
      s = bid(s, S, 27);
      s = bid(s, E, 28);
      s = bid(s, S, 28); // hold
      expect(Engine.legalActions(s, E), [const PassMove()]);
      s = pass(s, E);
      expect(Engine.legalActions(s, N), [const PassMove()]);
      s = pass(s, N);
      s = pass(s, W);
      expect(s.bidder, S);
      expect(s.bid, 28);
    });

    test('A6 illegal bids are rejected', () {
      var s = freshMatch(dealer: W);
      reject(s, S, const BidMove(15), RejectCode.illegalMove);
      s = bid(s, S, 16);
      reject(s, E, const BidMove(16), RejectCode.illegalMove);
      reject(s, E, const BidMove(29), RejectCode.illegalMove);
      s = bid(s, E, 17);
      reject(s, S, const BidMove(16), RejectCode.illegalMove);
      reject(s, N, const BidMove(18), RejectCode.notYourTurn);
      s = pass(s, S);
      expect(s.turn, N);
      s = bid(s, N, 18);
      reject(s, S, const BidMove(19), RejectCode.notYourTurn); // passed earlier
    });
  });

  group('11.2 Choosing trump', () {
    test('C1 six options are always offered', () {
      final s = contractN16();
      expect(
        Engine.legalActions(s, N),
        [for (final c in TrumpChoice.values) ChooseTrumpMove(c)],
      );
      expect(TrumpChoice.values.length, 6);
    });

    test('C2 secret suit: no card set aside; only the bidder knows', () {
      var s = choose(contractN16(), TrumpChoice.hearts);
      expect(s.hands[N].length, 4);
      expect(s.faceDown, isNull);
      expect(s.trumpSuit, Suit.hearts);
      for (final seat in [S, E, W]) {
        final v = Engine.viewFor(s, seat);
        expect(v.trumpChoice, isNull);
        expect(v.trumpSuit, isNull);
        expect(v.hasFaceDownCard, isFalse);
      }
      expect(Engine.viewFor(s, N).trumpChoice, TrumpChoice.hearts);
      expect(Engine.viewFor(s, N).trumpSuit, Suit.hearts);
    });

    test('C3 Joker: reveal shows no trump, any card legal, no marriage', () {
      var s = playPosition(
        bidder: N,
        bid: 16,
        choice: TrumpChoice.joker,
        hands: {E: 'AH', N: 'KH', W: '8S 7D QD', S: '8C KS QS'},
        trick: [(E, 'KC'), (N, '7C')],
        turn: W,
      );
      expect(Engine.legalActions(s, W), contains(const CallRevealMove()));
      s = act(s, W, const CallRevealMove());
      expect(s.trumpRevealed, isTrue);
      expect(s.trumpSuit, isNull);
      expect(s.mustPlayTrump, isFalse);
      expect(Engine.viewFor(s, E).trumpChoice, TrumpChoice.joker);
      expect(legalCards(s, W), unorderedEquals(['8S', '7D', 'QD']));
      s = play(s, W, '7D');
      expect(Engine.legalActions(s, S), isNot(contains(const ClaimPairMove())),
          reason: 'S holds K and Q of spades but there is no trump');
      s = play(s, S, '8C');
      expect(s.completedTricks.last.winner, E);
    });

    test('C4 7th card: the bidder\'s 7th card is set aside after deal 2', () {
      var s = choose(contractN16(), TrumpChoice.seventhCard);
      expect(s.faceDown, isNull, reason: 'not known until the second deal');
      expect(s.trumpSuit, isNull);
      expect(Engine.viewFor(s, N).trumpChoice, TrumpChoice.seventhCard);
      s = act(s, W, const NoDoubleMove());
      s = act(s, E, const NoDoubleMove());
      // Dealer S: second-deal batches go E (16-19), N (20-23), W, S.
      final seventh = s.deck[22];
      expect(s.faceDown, seventh);
      expect(s.trumpSuit, seventh.suit);
      expect(s.hands[N].length, 7);
      expect(s.hands[N], isNot(contains(seventh)));
      final nView = Engine.viewFor(s, N);
      expect(nView.myFaceDownCard, seventh);
      expect(nView.hasFaceDownCard, isTrue);
      expect(nView.handCounts[N], 7);
      final eView = Engine.viewFor(s, E);
      expect(eView.myFaceDownCard, isNull);
      expect(eView.trumpSuit, isNull);
      expect(eView.trumpChoice, isNull);
      expect(eView.hasFaceDownCard, isFalse);
      expect(eView.handCounts[N], 8);
    });

    test('C5 trump never revealed: J of the secret suit has no power', () {
      var s = playPosition(
        bidder: N,
        bid: 18,
        choice: TrumpChoice.clubs,
        hands: {E: '7H 8C', N: 'JC KD', W: '7S QD', S: '8D KS'},
        turn: E,
      );
      s = play(s, E, '7H');
      s = play(s, N, 'JC');
      s = play(s, W, '7S');
      s = play(s, S, '8D');
      expect(s.completedTricks.last.winner, E);
      expect(s.trumpRevealed, isFalse);

      // A whole hand can finish with trump still hidden, scored normally.
      var t = playPosition(
        bidder: N,
        bid: 18,
        choice: TrumpChoice.clubs,
        hands: {N: '7S', W: '8S', S: 'QS', E: 'KS'},
        turn: N,
        trickNumber: 8,
        cardPoints: [19, 9],
      );
      t = play(t, N, '7S');
      t = play(t, W, '8S');
      t = play(t, S, 'QS');
      t = play(t, E, 'KS');
      expect(t.lastHandResult!.trumpChoice, TrumpChoice.clubs);
      expect(t.lastHandResult!.scoreChange, 1);
    });
  });

  group('11.3 Doubling', () {
    // Dealer S, contract N 18, trump chosen. Opponents: W then E.
    MatchState contractN18() {
      var s = freshMatch();
      s = pass(s, E);
      s = bid(s, N, 18);
      s = pass(s, W);
      s = pass(s, S);
      s = choose(s, TrumpChoice.hearts);
      expect(s.phase, Phase.doubleOpp);
      expect(s.turn, W);
      return s;
    }

    test('D1 both opponents say no double -> x1', () {
      var s = contractN18();
      s = act(s, W, const NoDoubleMove());
      expect(s.turn, E);
      s = act(s, E, const NoDoubleMove());
      expect(s.multiplier, 1);
      expect(s.phase, Phase.play);
    });

    test('D2 W doubles, N and S decline -> x2', () {
      var s = contractN18();
      s = act(s, W, const DoubleMove());
      expect(s.turn, N);
      s = act(s, N, const NoRedoubleMove());
      expect(s.turn, S);
      s = act(s, S, const NoRedoubleMove());
      expect(s.multiplier, 2);
      expect(s.phase, Phase.play);
    });

    test('D3 E doubles, N redoubles -> x4', () {
      var s = contractN18();
      s = act(s, W, const NoDoubleMove());
      s = act(s, E, const DoubleMove());
      s = act(s, N, const RedoubleMove());
      expect(s.multiplier, 4);
      expect(s.phase, Phase.play);
    });

    test('D4 W doubles, N declines, S redoubles -> x4', () {
      var s = contractN18();
      s = act(s, W, const DoubleMove());
      s = act(s, N, const NoRedoubleMove());
      s = act(s, S, const RedoubleMove());
      expect(s.multiplier, 4);
      expect(s.redoubledBy, S);
    });

    test('D5 illegal doubling is rejected', () {
      final s = contractN18();
      reject(s, N, const DoubleMove(), RejectCode.notYourTurn);
      reject(s, S, const DoubleMove(), RejectCode.notYourTurn);
      reject(s, E, const DoubleMove(), RejectCode.notYourTurn);
      reject(s, W, const RedoubleMove(), RejectCode.illegalMove);
    });
  });

  group('11.4 First lead', () {
    MatchState toPlay(MatchState s) {
      s = choose(s, TrumpChoice.spades);
      s = act(s, s.turn!, const NoDoubleMove());
      s = act(s, s.turn!, const NoDoubleMove());
      expect(s.phase, Phase.play);
      return s;
    }

    List<int> trickOneOrder(MatchState s) {
      final order = <int>[];
      for (var i = 0; i < 4; i++) {
        final seat = s.turn!;
        order.add(seat);
        s = act(s, seat,
            Engine.legalActions(s, seat).whereType<PlayCardMove>().first);
      }
      return order;
    }

    test('L1 contract N: W leads, N plays last', () {
      final s = toPlay(contractN16());
      expect(s.turn, W);
      expect(trickOneOrder(s), [W, S, E, N]);
    });

    test('L2 contract E (dealer W): N leads, E plays last', () {
      var s = freshMatch(dealer: W);
      s = bid(s, S, 16);
      s = bid(s, E, 17);
      s = pass(s, S);
      s = pass(s, N);
      s = pass(s, W);
      expect(s.bidder, E);
      s = toPlay(s);
      expect(s.turn, N);
      expect(trickOneOrder(s), [N, W, S, E]);
    });
  });

  group('11.5 Trick winner', () {
    test('T1 off-suit Jack loses (trump hidden)', () {
      var s = playPosition(
        bidder: N,
        bid: 18,
        choice: TrumpChoice.spades,
        hands: {E: '7H 8C', N: 'JS KD', W: '7C QD', S: '8D KC'},
        turn: E,
      );
      s = play(s, E, '7H');
      expect(Engine.legalActions(s, N), contains(const CallRevealMove()));
      s = play(s, N, 'JS');
      s = play(s, W, '7C');
      s = play(s, S, '8D');
      expect(s.completedTricks.last.winner, E);
      expect(s.cardPoints, [0, 3]);
      expect(s.trumpRevealed, isFalse);
    });

    test('T2 a low active trump beats high cards of the led suit', () {
      var s = playPosition(
        bidder: N,
        bid: 18,
        choice: TrumpChoice.hearts,
        revealed: true,
        hands: {E: 'JS 8C', N: '9S KD', W: '7H QD', S: 'AS KC'},
        turn: E,
      );
      s = play(s, E, 'JS');
      s = play(s, N, '9S');
      s = play(s, W, '7H');
      s = play(s, S, 'AS');
      expect(s.completedTricks.last.winner, W);
      expect(s.cardPoints, [0, 6]);
    });

    test('trickWinnerIndex basics', () {
      expect(trickWinnerIndex(cards('7H JS 9C AD')), 0);
      expect(trickWinnerIndex(cards('7H JS 9C AD'), activeTrump: Suit.spades), 1);
      expect(trickWinnerIndex(cards('KD 7D JD 9D')), 2);
    });
  });

  group('11.6 Reveals', () {
    MatchState r1Position() => playPosition(
          bidder: N,
          bid: 18,
          choice: TrumpChoice.diamonds,
          hands: {E: 'AH', N: 'KH', W: '8S 7D QH', S: '8C KS'},
          trick: [(E, 'KC'), (N, '7C')],
          turn: W,
        );

    test('R1 discard or call (secret suit); calling moves no card', () {
      final s = r1Position();
      expect(
        Engine.legalActions(s, W),
        unorderedEquals([
          PlayCardMove(c('8S')),
          PlayCardMove(c('7D')),
          PlayCardMove(c('QH')),
          const CallRevealMove(),
        ]),
      );
      expect(play(s, W, '8S').trumpRevealed, isFalse);
      final b = act(s, W, const CallRevealMove());
      expect(b.trumpRevealed, isTrue);
      expect(b.revealedTrumpCard, isNull);
      expect(b.hands[N], cards('KH'), reason: 'no card set aside, none returned');
      expect(b.turn, W);
      expect(b.mustPlayTrump, isTrue);
      expect(Engine.viewFor(b, E).trumpSuit, Suit.diamonds);
    });

    test('R2 caller holding trump must play it', () {
      var s = act(r1Position(), W, const CallRevealMove());
      reject(s, W, PlayCardMove(c('8S')), RejectCode.illegalMove);
      reject(s, W, PlayCardMove(c('QH')), RejectCode.illegalMove);
      expect(legalCards(s, W), ['7D']);
      s = play(s, W, '7D');
      expect(s.mustPlayTrump, isFalse);
    });

    test('R3 restriction clears after the caller\'s card', () {
      var s = act(r1Position(), W, const CallRevealMove());
      s = play(s, W, '7D');
      s = play(s, S, '8C');
      expect(s.completedTricks.last.winner, W);
      s = play(s, W, '8S');
      expect(s.currentTrick.single.card, c('8S'));
    });

    test('R4 7th card: bidder calls; the returned card is their only trump', () {
      var s = playPosition(
        bidder: N,
        bid: 18,
        choice: TrumpChoice.seventhCard,
        faceDown: 'JD',
        hands: {E: 'AH', N: 'KH 8S', W: 'QS', S: 'KS'},
        trick: [(E, 'QC')],
        turn: N,
      );
      s = act(s, N, const CallRevealMove());
      expect(s.hands[N], contains(c('JD')));
      reject(s, N, PlayCardMove(c('KH')), RejectCode.illegalMove);
      expect(legalCards(s, N), ['JD']);
    });

    test('R5 caller holding no trump may play any card', () {
      var s = playPosition(
        bidder: N,
        bid: 18,
        choice: TrumpChoice.diamonds,
        hands: {E: 'AH', N: 'KH', W: '8H KS', S: 'KC'},
        trick: [(E, '10C'), (N, 'AC')],
        turn: W,
      );
      s = act(s, W, const CallRevealMove());
      expect(legalCards(s, W), unorderedEquals(['8H', 'KS']));
      s = play(s, W, '8H');
      expect(s.mustPlayTrump, isFalse);
    });

    test('R6 7th card: forced reveal when following', () {
      var s = playPosition(
        bidder: N,
        bid: 18,
        choice: TrumpChoice.seventhCard,
        faceDown: 'QS',
        hands: {E: 'AH', N: 'KH 8D', W: 'QH', S: 'KC'},
        trick: [(E, '7S')],
        turn: N,
      );
      expect(Engine.legalActions(s, N), [PlayCardMove(c('QS'))]);
      reject(s, N, const CallRevealMove(), RejectCode.illegalMove);
      s = play(s, N, 'QS');
      expect(s.trumpRevealed, isTrue);
      expect(s.revealedTrumpCard, c('QS'));
    });

    test('R7 7th card: forced reveal leading trick 8', () {
      var s = playPosition(
        bidder: N,
        bid: 18,
        choice: TrumpChoice.seventhCard,
        faceDown: '10H',
        hands: {E: '7S', N: '', W: '8S', S: 'QS'},
        turn: N,
        trickNumber: 8,
        cardPoints: [10, 17],
      );
      expect(Engine.legalActions(s, N), [PlayCardMove(c('10H'))]);
      s = play(s, N, '10H');
      expect(s.trumpRevealed, isTrue);
    });

    test('R8 reveal partway through a trick applies to the whole trick', () {
      var s = playPosition(
        bidder: N,
        bid: 18,
        choice: TrumpChoice.spades,
        hands: {E: '7H 8C', N: 'JS KD', W: '7C QD', S: '8D 7S'},
        turn: E,
      );
      s = play(s, E, '7H');
      s = play(s, N, 'JS');
      s = play(s, W, '7C');
      s = act(s, S, const CallRevealMove());
      expect(legalCards(s, S), ['7S']);
      s = play(s, S, '7S');
      expect(s.completedTricks.last.winner, N);
      expect(s.cardPoints, [3, 0]);
    });
  });

  group('11.7 Marriage and target limits', () {
    test('M1 bidding team marriage: 20 -> 16, NS 17 makes it', () {
      var s = playPosition(
        bidder: N,
        bid: 20,
        choice: TrumpChoice.hearts,
        revealed: true,
        hands: {S: 'KH QH', E: 'KC 7C', N: '8C 7D', W: 'QC 8D'},
        turn: S,
        trickNumber: 7,
        cardPoints: [17, 11],
        scores: [1, 0],
      );
      s = act(s, S, const ClaimPairMove());
      expect(s.turn, S);
      for (final p in [(S, 'KH'), (E, 'KC'), (N, '8C'), (W, 'QC'),
                       (S, 'QH'), (E, '7C'), (N, '7D'), (W, '8D')]) {
        s = play(s, p.$1, p.$2);
      }
      final r = s.lastHandResult!;
      expect(r.target, 16);
      expect(r.pairClaimedBy, S);
      expect(r.scoreChange, 1);
      expect(s.scores, [2, 0]);
    });

    test('M2 opponents marriage: 22 -> 26, NS 24 fails', () {
      var s = playPosition(
        bidder: N,
        bid: 22,
        choice: TrumpChoice.hearts,
        revealed: true,
        hands: {E: 'KH QH', N: 'KC 7C', W: '8C 7D', S: 'QC 8D'},
        turn: E,
        trickNumber: 7,
        cardPoints: [24, 4],
        scores: [0, 3],
      );
      s = act(s, E, const ClaimPairMove());
      for (final p in [(E, 'KH'), (N, 'KC'), (W, '8C'), (S, 'QC'),
                       (E, 'QH'), (N, '7C'), (W, '7D'), (S, '8D')]) {
        s = play(s, p.$1, p.$2);
      }
      expect(s.lastHandResult!.target, 26);
      expect(s.scores, [-1, 3]);
    });

    test('M3 target limits', () {
      expect(targetFor(bid: 18, bidder: N, pairClaimedBy: S), 16);
      expect(targetFor(bid: 26, bidder: N, pairClaimedBy: E), 28);
      expect(targetFor(bid: 20, bidder: N), 20);
    });

    test('M4 illegal claims are rejected (incl. after a Joker reveal)', () {
      final hidden = playPosition(
        bidder: N, bid: 18, choice: TrumpChoice.hearts,
        hands: {S: 'KH QH', E: 'KC', N: '8C', W: 'QC'}, turn: S);
      reject(hidden, S, const ClaimPairMove(), RejectCode.illegalMove);
      final one = playPosition(
        bidder: N, bid: 18, choice: TrumpChoice.hearts, revealed: true,
        hands: {S: 'KH 8S', E: 'QH', N: '8C', W: 'QC'}, turn: S);
      reject(one, S, const ClaimPairMove(), RejectCode.illegalMove);
      final offTurn = playPosition(
        bidder: N, bid: 18, choice: TrumpChoice.hearts, revealed: true,
        hands: {S: 'KH QH', E: 'KC', N: '8C', W: 'QC'}, turn: E);
      reject(offTurn, S, const ClaimPairMove(), RejectCode.notYourTurn);
      final claimed =
          act((offTurn.toDraft()..turn = S).build(), S, const ClaimPairMove());
      reject(claimed, S, const ClaimPairMove(), RejectCode.illegalMove);
      final joker = playPosition(
        bidder: N, bid: 18, choice: TrumpChoice.joker, revealed: true,
        hands: {S: 'KH QH', E: 'KC', N: '8C', W: 'QC'}, turn: S);
      reject(joker, S, const ClaimPairMove(), RejectCode.illegalMove);
    });
  });

  group('11.8 Scoring and match end', () {
    MatchState lastTrick({
      required int bidder,
      required int bid,
      required List<int> cardPoints,
      required List<int> scores,
      int multiplier = 1,
      int handNumber = 1,
      int dealer = S,
    }) =>
        playPosition(
          bidder: bidder,
          bid: bid,
          choice: TrumpChoice.spades,
          revealed: true,
          hands: {N: '7S', W: '8S', S: 'QS', E: 'KS'},
          turn: N,
          trickNumber: 8,
          cardPoints: cardPoints,
          scores: scores,
          multiplier: multiplier,
          handNumber: handNumber,
          dealer: dealer,
        );

    MatchState finish(MatchState s) {
      s = play(s, N, '7S');
      s = play(s, W, '8S');
      s = play(s, S, 'QS');
      return play(s, E, 'KS');
    }

    test('S1 +5 -> +7 ends the match; later actions rejected', () {
      final s = finish(lastTrick(
          bidder: N, bid: 20, cardPoints: [21, 7], scores: [5, 2], multiplier: 2));
      expect(s.scores, [7, 2]);
      expect(s.phase, Phase.matchEnd);
      expect(s.winnerTeam, Teams.ns);
      reject(s, N, const PassMove(), RejectCode.matchOver);
    });

    test('S2 reaching -6 loses', () {
      final s = finish(
          lastTrick(bidder: E, bid: 17, cardPoints: [13, 15], scores: [1, -5]));
      expect(s.scores, [1, -6]);
      expect(s.winnerTeam, Teams.ns);
    });

    test('S3 doubled failure costs 2', () {
      final s = finish(lastTrick(
          bidder: W, bid: 19, cardPoints: [10, 18], scores: [0, 0], multiplier: 2));
      expect(s.scores, [0, -2]);
      expect(s.phase, Phase.auction);
    });

    test('S4 moving on keeps lastHandResult; next dealer E, N acts first', () {
      var s = finish(lastTrick(
          bidder: N, bid: 18, cardPoints: [19, 9], scores: [1, 0],
          handNumber: 3, dealer: S));
      final r = s.lastHandResult!;
      expect(r.handNumber, 3);
      expect(r.trumpChoice, TrumpChoice.spades);
      expect(r.cardPoints, [19, 9]);
      expect(r.scores, [2, 0]);
      expect(s.handNumber, 4);
      expect(s.dealer, E);
      expect(s.turn, N);
      s = pass(s, N);
      expect(s.lastHandResult!.handNumber, 3);
    });
  });

  group('11.10 Full-hand replay', () {
    test('H1 seed 1, dealer S: the recorded hand replays exactly', () {
      var s = freshMatch(seed: 1, dealer: S);
      expect(s.deck.map((x) => x.code).join(' '),
          'KS 8D 7H AS 9S 10S AC AH QD 8H QC JC 10C 9D 7C 10D '
          '8S 7S QS QH 7D JH AD 9C 9H KC 8C 10H JS JD KD KH');
      s = pass(s, E);
      s = bid(s, N, 16);
      s = pass(s, W);
      s = pass(s, S);
      s = choose(s, TrumpChoice.spades);
      s = act(s, W, const NoDoubleMove());
      s = act(s, E, const NoDoubleMove());
      expect(s.hands[N], cards('9S 10S AC AH 7D JH AD 9C'));
      expect(s.turn, W);

      void trick(List<(int, String)> plays, int winner, int points) {
        for (final (seat, card) in plays) {
          s = play(s, seat, card);
        }
        if (s.phase == Phase.play) {
          expect(s.completedTricks.last.winner, winner);
          expect(s.completedTricks.last.points, points);
        }
      }

      trick([(W, 'JC'), (S, '7C'), (E, 'AS'), (N, 'AC')], W, 5);
      trick([(W, '8H'), (S, 'KH'), (E, '7H'), (N, 'JH')], N, 3);
      s = play(s, N, '9C');
      s = play(s, W, '8C');
      s = play(s, S, '10C');
      s = act(s, E, const CallRevealMove());
      s = act(s, E, const ClaimPairMove());
      expect(legalCards(s, E), unorderedEquals(['KS', '8S', '7S', 'QS']));
      trick([(E, '7S')], E, 3);
      trick([(E, '8D'), (N, '7D'), (W, 'QD'), (S, 'KD')], S, 0);
      trick([(S, 'JS'), (E, '8S'), (N, '9S'), (W, 'QC')], S, 5);
      trick([(S, 'JD'), (E, 'QS'), (N, 'AD'), (W, '9H')], E, 6);
      trick([(E, 'QH'), (N, 'AH'), (W, '10H'), (S, '9D')], N, 4);
      expect(s.cardPoints, [12, 14]);
      trick([(N, '10S'), (W, 'KC'), (S, '10D'), (E, 'KS')], N, 2);

      final r = s.lastHandResult!;
      expect(r.target, 20);
      expect(r.pairClaimedBy, E);
      expect(r.cardPoints, [14, 14]);
      expect(r.scoreChange, -1);
      expect(s.dealer, E);
    });
  });

  group('11.9 Skip', () {
    MatchState pos({
      required List<int> points,
      int bid = 20,
      TrumpChoice choice = TrumpChoice.hearts,
      bool revealed = true,
      List<List<(int, String)>> completed = const [],
    }) =>
        playPosition(
          bidder: N,
          bid: bid,
          choice: choice,
          revealed: revealed,
          hands: {N: '7S', W: '8S', S: 'QS', E: 'AS'},
          turn: N,
          cardPoints: points,
          completed: completed,
        );

    test('K1 bid achieved', () {
      expect(Engine.canSkip(pos(bid: 18, points: [18, 2])), isTrue);
      expect(Engine.canSkip(pos(bid: 18, points: [17, 2])), isFalse);
    });

    test('K2 pair still possible -> opponents need 13', () {
      expect(Engine.pairStillPossible(pos(points: [5, 12])), isTrue);
      expect(Engine.canSkip(pos(points: [5, 12])), isFalse);
      expect(Engine.canSkip(pos(points: [5, 13])), isTrue);
    });

    test('K3 no pair possible -> opponents need 28 - target + 1', () {
      const kHPlayed = [[(E, 'KH'), (N, '7H'), (W, '8H'), (S, '9C')]];
      expect(Engine.pairStillPossible(pos(points: [5, 8], completed: kHPlayed)),
          isFalse);
      expect(Engine.canSkip(pos(points: [5, 8], completed: kHPlayed)), isFalse);
      expect(Engine.canSkip(pos(points: [5, 9], completed: kHPlayed)), isTrue);
    });

    test('K4 trump hidden: any suit with K and Q unplayed counts', () {
      expect(Engine.canSkip(pos(revealed: false, points: [0, 12])), isFalse);
      expect(Engine.canSkip(pos(revealed: false, points: [0, 13])), isTrue);
      const allBroken = [
        [(E, 'KS'), (N, 'KH'), (W, 'KD'), (S, 'KC')],
      ];
      final p8 = pos(revealed: false, points: [0, 8], completed: allBroken);
      expect(Engine.pairStillPossible(p8), isFalse);
      expect(Engine.canSkip(p8), isFalse);
      expect(Engine.canSkip(pos(revealed: false, points: [0, 9], completed: allBroken)),
          isTrue);
    });

    test('K5 Joker revealed: no pair, threshold 28 - 24 + 1 = 5', () {
      final j4 = pos(bid: 24, choice: TrumpChoice.joker, points: [0, 4]);
      expect(Engine.pairStillPossible(j4), isFalse);
      expect(Engine.canSkip(j4), isFalse);
      expect(Engine.canSkip(pos(bid: 24, choice: TrumpChoice.joker, points: [0, 5])),
          isTrue);
    });

    test('K6 never during bidding', () {
      expect(Engine.canSkip(freshMatch()), isFalse);
    });
  });
}
