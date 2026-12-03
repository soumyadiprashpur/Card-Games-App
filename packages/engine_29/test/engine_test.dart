// Transition, legality, versioning, serialization, information-leak and
// resume tests (PLAN.md §8).
import 'dart:convert';

import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

import 'helpers.dart';

String js(Object? o) => jsonEncode(o);

void main() {
  group('versioning', () {
    test('stale expectedVersion is rejected; version increases by 1', () {
      final s = freshMatch();
      expect(s.stateVersion, 0);
      final action = GameAction(
          seat: E, move: const PassMove(), actionId: 'a1', expectedVersion: 0);
      final s1 = (Engine.apply(s, action) as Accepted).state;
      expect(s1.stateVersion, 1);
      // The same action again (a retry) is now stale and is not applied twice.
      final retry = Engine.apply(s1, action);
      expect((retry as Rejected).code, RejectCode.wrongVersion);
      final future = GameAction(
          seat: N, move: const PassMove(), actionId: 'a2', expectedVersion: 5);
      expect((Engine.apply(s1, future) as Rejected).code, RejectCode.wrongVersion);
    });

    test('only the seat on turn has legal actions', () {
      final s = freshMatch();
      expect(Engine.legalActions(s, E), isNotEmpty);
      for (final seat in [S, N, W]) {
        expect(Engine.legalActions(s, seat), isEmpty);
      }
    });

    test('out-of-range action seats return a rejection', () {
      final s = freshMatch();
      for (final seat in [-1, 4, 7]) {
        reject(s, seat, const PassMove(), RejectCode.notYourTurn);
      }
    });

    test('dealing: 4 cards each, first deal from the dealer\'s right', () {
      final s = freshMatch(seed: 9, dealer: W);
      expect(s.dealer, W);
      expect(s.turn, S);
      expect(s.hands[S], s.deck.sublist(0, 4));
      expect(s.hands[E], s.deck.sublist(4, 8));
      expect(s.hands[N], s.deck.sublist(8, 12));
      expect(s.hands[W], s.deck.sublist(12, 16));
    });

    test('second deal: 8 cards each (7th card: bidder 7 + face-down)', () {
      var s = freshMatch(seed: 3);
      s = bid(s, E, 16);
      s = pass(s, N);
      s = pass(s, W);
      s = pass(s, S);
      s = act(s, E, const ChooseTrumpMove(TrumpChoice.seventhCard));
      s = act(s, N, const NoDoubleMove());
      s = act(s, S, const NoDoubleMove());
      expect(s.phase, Phase.play);
      for (final seat in [S, N, W]) {
        expect(s.hands[seat].length, 8);
      }
      expect(s.hands[E].length, 7);
      expect(s.faceDown, isNotNull);
      expect(s.turn, N, reason: 'next(bidder E) leads');
    });
  });

  group('serialization', () {
    test('moves and actions round-trip through JSON', () {
      final moves = <Move>[
        const BidMove(21), const PassMove(),
        const ChooseTrumpMove(TrumpChoice.diamonds),
        const ChooseTrumpMove(TrumpChoice.joker),
        const ChooseTrumpMove(TrumpChoice.seventhCard),
        const DoubleMove(), const NoDoubleMove(), const RedoubleMove(),
        const NoRedoubleMove(), PlayCardMove(c('10C')), const CallRevealMove(),
        const ClaimPairMove(),
      ];
      for (final m in moves) {
        final a = GameAction(seat: W, move: m, actionId: 'x', expectedVersion: 7);
        final back = GameAction.fromJson(
            (jsonDecode(js(a.toJson())) as Map).cast<String, Object?>());
        expect(back.move, m);
        expect(back.seat, W);
        expect(back.expectedVersion, 7);
      }
    });

    test('MatchState round-trips at every step of a bot match', () {
      var s = freshMatch(seed: 77);
      const bots = [MediumBot(), EasyBot(), MediumBot(), EasyBot()];
      for (var i = 0; i < 400 && s.phase != Phase.matchEnd; i++) {
        final back = MatchState.fromJson(
            (jsonDecode(js(s.toJson())) as Map).cast<String, Object?>());
        expect(js(back.toJson()), js(s.toJson()));
        s = (Engine.apply(s, botAction(s, bots[s.turn!])) as Accepted).state;
      }
    });
  });

  group('information leak', () {
    // Moves every card [seat] cannot see to random other hidden places,
    // keeping hand sizes, and swaps a hidden trump choice for another one
    // (including 7th card <-> a suit or Joker in the middle of a hand).
    // The seat's view and its bots' choices must not change.
    MatchState scrambleHidden(MatchState s, int seat, Rng rng) {
      final d = s.toDraft();
      if (seat != d.bidder && !d.trumpRevealed && d.trumpChoice != null) {
        final bidder = d.bidder!;
        final old = d.trumpChoice!;
        final options = [
          for (final o in TrumpChoice.values)
            if (o != TrumpChoice.seventhCard ||
                d.phase != Phase.play ||
                old == TrumpChoice.seventhCard ||
                d.hands[bidder].isNotEmpty)
              o,
        ];
        final choice = options[rng.nextInt(options.length)];
        d.trumpChoice = choice;
        d.trumpSuit = choice.suit;
        if (d.phase == Phase.play && choice != old) {
          if (old == TrumpChoice.seventhCard) {
            d.hands[bidder] = [...d.hands[bidder], d.faceDown!];
            d.faceDown = null;
          }
          if (choice == TrumpChoice.seventhCard) {
            final hand = List.of(d.hands[bidder]);
            d.faceDown = hand.removeAt(rng.nextInt(hand.length));
            d.hands[bidder] = hand;
          }
        }
        if (d.phase == Phase.play && choice == TrumpChoice.seventhCard) {
          d.trumpSuit = d.faceDown!.suit;
        }
      }
      final others = [for (var o = 0; o < 4; o++) if (o != seat) o];
      final pool = <Card>[for (final o in others) ...d.hands[o]];
      final hideFaceDown = d.faceDown != null && seat != d.bidder;
      if (hideFaceDown) pool.add(d.faceDown!);
      final dealt = d.phase == Phase.play ? 32 : 16;
      pool.addAll(d.deck.sublist(dealt));
      for (var i = pool.length - 1; i > 0; i--) {
        final j = rng.nextInt(i + 1);
        final t = pool[i];
        pool[i] = pool[j];
        pool[j] = t;
      }
      var k = 0;
      for (final o in others) {
        final n = d.hands[o].length;
        d.hands[o] = pool.sublist(k, k + n);
        k += n;
      }
      if (hideFaceDown) {
        d.faceDown = pool[k++];
        d.trumpSuit = d.faceDown!.suit;
      }
      final rest = pool.sublist(k);
      d.deck = [...d.deck.sublist(0, dealt), ...rest];
      return d.build();
    }

    test('views and bot decisions ignore hidden cards', () {
      const botsUnderTest = <Bot>[
        RandomBot(),
        EasyBot(),
        MediumBot(),
        // Few samples to keep the test fast; the logic is the same.
        HardBot(playWorlds: 6, bidWorlds: 6, trumpWorlds: 6, doubleWorlds: 6),
      ];
      const players = [MediumBot(), MediumBot(), MediumBot(), MediumBot()];
      final rng = Rng(2024);
      var checked = 0;
      for (var seed = 1; seed <= 20; seed++) {
        var s = freshMatch(seed: seed);
        for (var i = 0; i < 300 && s.phase != Phase.matchEnd; i++) {
          final seat = s.turn!;
          final alt = scrambleHidden(s, seat, rng);
          expect(js(Engine.viewFor(alt, seat).toJson()),
              js(Engine.viewFor(s, seat).toJson()));
          expect(Engine.legalActions(alt, seat), Engine.legalActions(s, seat));
          for (final b in botsUnderTest) {
            final m1 = b.choose(Engine.viewFor(s, seat),
                Engine.legalActions(s, seat), botRng(1, s.stateVersion, seat));
            final m2 = b.choose(Engine.viewFor(alt, seat),
                Engine.legalActions(alt, seat), botRng(1, s.stateVersion, seat));
            expect(m2, m1);
          }
          checked++;
          s = (Engine.apply(s, botAction(s, players[seat])) as Accepted).state;
        }
      }
      expect(checked, greaterThan(1000));
    });

    test('non-bidders never see the trump before the reveal', () {
      var s = freshMatch(seed: 5);
      s = pass(s, E);
      s = bid(s, N, 17);
      s = pass(s, W);
      s = pass(s, S);
      s = act(s, N, const ChooseTrumpMove(TrumpChoice.hearts));
      for (final seat in [S, E, W]) {
        final v = Engine.viewFor(s, seat);
        expect(v.trumpSuit, isNull);
        expect(v.myFaceDownCard, isNull);
        expect(v.trumpChoice, isNull);
        expect(v.hasFaceDownCard, isFalse);
        expect(js(v.toJson()), isNot(contains('matchSeed')));
        expect(js(v.toJson()), isNot(contains('deck')));
      }
      final bidderView = Engine.viewFor(s, N);
      expect(bidderView.trumpSuit, s.trumpSuit);
      expect(bidderView.trumpChoice, TrumpChoice.hearts);
    });

    test('seventh card and regular suit look identical to non-bidders', () {
      var contract = freshMatch(seed: 5);
      contract = pass(contract, E);
      contract = bid(contract, N, 17);
      contract = pass(contract, W);
      contract = pass(contract, S);

      MatchState startPlay(TrumpChoice choice) {
        var s = act(contract, N, ChooseTrumpMove(choice));
        s = act(s, W, const NoDoubleMove());
        return act(s, E, const NoDoubleMove());
      }

      final suit = startPlay(TrumpChoice.hearts);
      final seventh = startPlay(TrumpChoice.seventhCard);
      expect(seventh.faceDown, isNotNull);
      for (final seat in [S, E, W]) {
        expect(Engine.viewFor(seventh, seat).toJson(),
            Engine.viewFor(suit, seat).toJson());
        expect(Engine.legalActions(seventh, seat), Engine.legalActions(suit, seat));
      }
      const bot = HardBot(playWorlds: 6);
      expect(botAction(seventh, bot).move, botAction(suit, bot).move);
    });
  });

  group('resume', () {
    test('save/restore at any point gives an identical match', () {
      const bots = [MediumBot(), EasyBot(), MediumBot(), EasyBot()];
      for (var seed = 1; seed <= 25; seed++) {
        final straight = playOut(freshMatch(seed: seed), bots);
        expect(straight.phase, Phase.matchEnd);

        var s = freshMatch(seed: seed);
        final rng = Rng(seed * 31);
        while (s.phase != Phase.matchEnd) {
          if (rng.nextInt(5) == 0) {
            // Simulate the app being killed: reload from the saved snapshot.
            s = MatchState.fromJson(
                (jsonDecode(js(s.toJson())) as Map).cast<String, Object?>());
          }
          s = (Engine.apply(s, botAction(s, bots[s.turn!])) as Accepted).state;
        }
        expect(js(s.toJson()), js(straight.toJson()), reason: 'seed $seed');
      }
    });

    test('save/restore with HardBot gives an identical match', () {
      // A light HardBot keeps this quick; it samples from the same views.
      const hard = HardBot(
          playWorlds: 8, bidWorlds: 10, trumpWorlds: 10, doubleWorlds: 10);
      const bots = [hard, MediumBot(), hard, MediumBot()];
      const seed = 7;
      final straight = playOut(freshMatch(seed: seed), bots);
      expect(straight.phase, Phase.matchEnd);
      var s = freshMatch(seed: seed);
      final rng = Rng(seed * 31);
      while (s.phase != Phase.matchEnd) {
        if (rng.nextInt(3) == 0) {
          s = MatchState.fromJson(
              (jsonDecode(js(s.toJson())) as Map).cast<String, Object?>());
        }
        s = (Engine.apply(s, botAction(s, bots[s.turn!])) as Accepted).state;
      }
      expect(js(s.toJson()), js(straight.toJson()));
    });
  });

  group('newMatch', () {
    test('firstDealer must be a seat (0-3)', () {
      for (final bad in [-1, 4, 7]) {
        expect(() => Engine.newMatch(matchSeed: 1, firstDealer: bad),
            throwsRangeError);
      }
      for (var ok = 0; ok < 4; ok++) {
        expect(Engine.newMatch(matchSeed: 1, firstDealer: ok).dealer, ok);
      }
    });
  });
}
