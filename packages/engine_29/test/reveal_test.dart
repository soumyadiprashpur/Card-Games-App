// Reveal information: who revealed trump, in which trick, and how
// (PLAN-v3 §A). These fields are public once trump is revealed and null
// (or false) before it.
import 'dart:convert';

import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

import 'helpers.dart';

String js(Object? o) => jsonEncode(o);

Map<String, Object?> roundTrip(Map<String, Object?> j) =>
    (jsonDecode(jsonEncode(j)) as Map).cast<String, Object?>();

void expectNoRevealInfo(MatchState s) {
  expect(s.revealedBy, isNull);
  expect(s.revealTrick, isNull);
  expect(s.revealForced, isFalse);
  for (var seat = 0; seat < 4; seat++) {
    final v = Engine.viewFor(s, seat);
    expect(v.revealedBy, isNull);
    expect(v.revealTrick, isNull);
    expect(v.revealForced, isFalse);
  }
}

void expectRevealInfo(MatchState s,
    {required int by, required int trick, required bool forced}) {
  expect(s.trumpRevealed, isTrue);
  expect(s.revealedBy, by);
  expect(s.revealTrick, trick);
  expect(s.revealForced, forced);
  for (var seat = 0; seat < 4; seat++) {
    final v = Engine.viewFor(s, seat);
    expect(v.revealedBy, by, reason: 'seat $seat');
    expect(v.revealTrick, trick, reason: 'seat $seat');
    expect(v.revealForced, forced, reason: 'seat $seat');
    final j = v.toJson();
    expect(j['revealedBy'], by);
    expect(j['revealTrick'], trick);
    expect(j['revealForced'], forced);
  }
}

void main() {
  group('called reveal', () {
    MatchState lastTrick() => playPosition(
          bidder: N,
          bid: 18,
          choice: TrumpChoice.hearts,
          hands: {E: '7S', N: '8S', W: '7H', S: '9S'},
          turn: E,
          trickNumber: 8,
          cardPoints: [10, 10],
        );

    test('records the caller and the trick; public to every seat', () {
      var s = lastTrick();
      expectNoRevealInfo(s);
      s = play(s, E, '7S');
      s = play(s, N, '8S');
      expectNoRevealInfo(s);
      s = act(s, W, const CallRevealMove());
      expectRevealInfo(s, by: W, trick: 8, forced: false);
      final back = MatchState.fromJson(roundTrip(s.toJson()));
      expect(js(back.toJson()), js(s.toJson()));
      expect(back.revealedBy, W);
      expect(back.revealTrick, 8);
    });

    test('mid-hand call records the current trick number', () {
      final s = act(
        playPosition(
          bidder: N,
          bid: 18,
          choice: TrumpChoice.diamonds,
          hands: {E: 'AH', N: 'KH', W: '8S 7D QH', S: '8C KS'},
          trick: [(E, 'KC'), (N, '7C')],
          turn: W,
          trickNumber: 3,
        ),
        W,
        const CallRevealMove(),
      );
      expectRevealInfo(s, by: W, trick: 3, forced: false);
    });

    test('the bidder calling with 7th card is not a forced reveal', () {
      final s = act(
        playPosition(
          bidder: N,
          bid: 18,
          choice: TrumpChoice.seventhCard,
          faceDown: 'JD',
          hands: {E: 'AH', N: 'KH 8S', W: 'QS', S: 'KS'},
          trick: [(E, 'QC')],
          turn: N,
          trickNumber: 6,
        ),
        N,
        const CallRevealMove(),
      );
      expectRevealInfo(s, by: N, trick: 6, forced: false);
    });

    test('hand result carries the trump and revealer; the next hand resets',
        () {
      var s = lastTrick();
      s = play(s, E, '7S');
      s = play(s, N, '8S');
      s = act(s, W, const CallRevealMove());
      s = play(s, W, '7H');
      s = play(s, S, '9S');
      expect(s.phase, Phase.auction, reason: 'next hand started');
      final r = s.lastHandResult!;
      expect(r.trumpChoice, TrumpChoice.hearts);
      expect(r.trumpSuit, Suit.hearts);
      expect(r.trumpRevealed, isTrue);
      expect(r.revealedBy, W);
      expect(r.revealTrick, 8);
      expect(r.revealForced, isFalse);
      expect(s.trumpRevealed, isFalse);
      expectNoRevealInfo(s);
      final back = HandResult.fromJson(roundTrip(r.toJson()));
      expect(js(back.toJson()), js(r.toJson()));
      expect(back.revealTrick, 8);
    });
  });

  group('forced 7th-card reveal', () {
    test('following: records the bidder, the trick, and forced', () {
      var s = playPosition(
        bidder: N,
        bid: 18,
        choice: TrumpChoice.seventhCard,
        faceDown: 'QS',
        hands: {E: 'AH', N: 'KH 8D', W: 'QH', S: 'KC'},
        trick: [(E, '7S')],
        turn: N,
        trickNumber: 5,
      );
      expectNoRevealInfo(s);
      s = play(s, N, 'QS');
      expectRevealInfo(s, by: N, trick: 5, forced: true);
      expect(s.revealedTrumpCard, c('QS'));
    });

    test('leading trick 8: hand result names the suit and the bidder', () {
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
      s = play(s, N, '10H');
      expectRevealInfo(s, by: N, trick: 8, forced: true);
      s = play(s, W, '8S');
      s = play(s, S, 'QS');
      s = play(s, E, '7S');
      final r = s.lastHandResult!;
      expect(r.trumpChoice, TrumpChoice.seventhCard);
      expect(r.trumpSuit, Suit.hearts);
      expect(r.trumpRevealed, isTrue);
      expect(r.revealedBy, N);
      expect(r.revealTrick, 8);
      expect(r.revealForced, isTrue);
      final back = HandResult.fromJson(roundTrip(r.toJson()));
      expect(back.revealForced, isTrue);
      expect(js(back.toJson()), js(r.toJson()));
      expectNoRevealInfo(s);
    });
  });

  group('Joker reveal', () {
    test('records the caller; no trump suit, nothing to follow', () {
      var s = playPosition(
        bidder: N,
        bid: 18,
        choice: TrumpChoice.joker,
        hands: {E: '7S', N: '8S', W: '7H', S: '9S'},
        turn: E,
        trickNumber: 8,
        cardPoints: [10, 10],
      );
      s = play(s, E, '7S');
      s = play(s, N, '8S');
      s = act(s, W, const CallRevealMove());
      expectRevealInfo(s, by: W, trick: 8, forced: false);
      expect(s.trumpSuit, isNull);
      expect(s.mustPlayTrump, isFalse);
      expect(Engine.viewFor(s, E).trumpChoice, TrumpChoice.joker);
      s = play(s, W, '7H');
      s = play(s, S, '9S');
      final r = s.lastHandResult!;
      expect(r.trumpChoice, TrumpChoice.joker);
      expect(r.trumpSuit, isNull);
      expect(r.trumpRevealed, isTrue);
      expect(r.revealedBy, W);
    });
  });

  group('never revealed', () {
    test('hand result: trump known, not revealed, no revealer', () {
      var s = playPosition(
        bidder: N,
        bid: 18,
        choice: TrumpChoice.spades,
        hands: {E: '7H', N: '8H', W: '9H', S: 'JH'},
        turn: E,
        trickNumber: 8,
        cardPoints: [10, 10],
      );
      for (final (seat, card) in [(E, '7H'), (N, '8H'), (W, '9H')]) {
        s = play(s, seat, card);
        expectNoRevealInfo(s);
      }
      s = play(s, S, 'JH');
      final r = s.lastHandResult!;
      expect(r.trumpChoice, TrumpChoice.spades);
      expect(r.trumpSuit, Suit.spades);
      expect(r.trumpRevealed, isFalse);
      expect(r.revealedBy, isNull);
      expect(r.revealTrick, isNull);
    });

    test('thrown-in hand has no trump info', () {
      var s = freshMatch();
      for (final seat in [E, N, W, S]) {
        s = pass(s, seat);
      }
      final r = s.lastHandResult!;
      expect(r.thrownIn, isTrue);
      expect(r.trumpSuit, isNull);
      expect(r.trumpRevealed, isFalse);
      expect(r.revealedBy, isNull);
    });
  });

  group('older saves', () {
    test('MatchState and HandResult JSON without the new keys still load', () {
      var s = playPosition(
        bidder: N,
        bid: 18,
        choice: TrumpChoice.hearts,
        hands: {E: '7S', N: '8S', W: '7H', S: '9S'},
        turn: E,
        trickNumber: 8,
        cardPoints: [10, 10],
      );
      s = play(s, E, '7S');
      s = play(s, N, '8S');
      s = act(s, W, const CallRevealMove());
      s = play(s, W, '7H');
      s = play(s, S, '9S');

      final j = roundTrip(s.toJson());
      j.remove('revealedBy');
      j.remove('revealTrick');
      j.remove('revealForced');
      final hr = (j['lastHandResult'] as Map).cast<String, Object?>()
        ..remove('trumpSuit')
        ..remove('trumpRevealed')
        ..remove('revealedBy')
        ..remove('revealTrick')
        ..remove('revealForced');
      j['lastHandResult'] = hr;

      final back = MatchState.fromJson(j);
      expect(back.revealedBy, isNull);
      expect(back.revealTrick, isNull);
      expect(back.revealForced, isFalse);
      final r = back.lastHandResult!;
      expect(r.trumpChoice, TrumpChoice.hearts);
      expect(r.trumpSuit, Suit.hearts, reason: 'falls back to the choice');
      expect(r.trumpRevealed, isFalse);
      expect(r.revealedBy, isNull);
      expect(r.revealTrick, isNull);
      expect(r.revealForced, isFalse);
    });
  });

  group('view masking', () {
    test('reveal fields stay hidden in views until trump is revealed', () {
      // A state that (wrongly) carries reveal fields before the reveal must
      // not leak them through a SeatView.
      final s = playPosition(
        bidder: N,
        bid: 18,
        choice: TrumpChoice.hearts,
        hands: {E: '7S', N: '8S', W: '7H', S: '9S'},
        turn: E,
        trickNumber: 8,
      );
      final d = s.toDraft()
        ..revealedBy = W
        ..revealTrick = 8
        ..revealForced = true;
      final odd = d.build();
      for (var seat = 0; seat < 4; seat++) {
        final v = Engine.viewFor(odd, seat);
        expect(v.revealedBy, isNull);
        expect(v.revealTrick, isNull);
        expect(v.revealForced, isFalse);
      }
    });
  });
}
