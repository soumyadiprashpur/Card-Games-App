// HardBot: simulator agreement with the engine, legality and determinism.
import 'dart:isolate';

import 'package:engine_29/engine_29.dart';
import 'package:engine_29/src/hard_bot.dart'
    show debugCheckHardBotSim, debugCheckSampledWorlds;
import 'package:test/test.dart';

void main() {
  test('HardBot simulator agrees with the engine on random play', () {
    var checked = 0;
    for (var seed = 1; seed <= 300; seed++) {
      var s = Engine.newMatch(matchSeed: seed, firstDealer: seed % 4);
      const bots = [RandomBot(), RandomBot(), RandomBot(), RandomBot()];
      for (var i = 0; i < 400 && s.phase != Phase.matchEnd; i++) {
        final action = botAction(s, bots[s.turn!]);
        final next = (Engine.apply(s, action) as Accepted).state;
        if (s.phase == Phase.play) {
          final err = debugCheckHardBotSim(s, action.move, next);
          expect(err, isNull, reason: 'seed $seed step $i: $err');
          checked++;
        }
        s = next;
      }
    }
    expect(checked, greaterThan(10000));
  });

  // A lighter HardBot keeps these tests quick; the default is stronger.
  const fastHard = HardBot(
    playWorlds: 40,
    rolloutExactCards: 8,
    bidWorlds: 80,
    trumpWorlds: 100,
    doubleWorlds: 80,
  );

  test('a bidder holding only trump reveals to win a trick worth points', () {
    // The bidder can't follow, holds nothing but trump, and an opponent is
    // winning a trick worth 2+ points. Playing a trump face down throws it
    // away; calling for the reveal wins the trick. (The reveal margin used
    // to block this when the call was better by only a few points.)
    const bots = [MediumBot(), MediumBot(), MediumBot(), MediumBot()];
    var cases = 0, calls = 0;
    for (var seed = 1; seed <= 400 && cases < 30; seed++) {
      var s = Engine.newMatch(matchSeed: seed, firstDealer: seed % 4);
      for (var i = 0; i < 400 && s.phase != Phase.matchEnd; i++) {
        final seat = s.turn!;
        if (s.phase == Phase.play &&
            seat == s.bidder &&
            s.trumpSuit != null &&
            s.currentTrick.isNotEmpty) {
          final legal = Engine.legalActions(s, seat);
          final hand = [...s.hands[seat], if (s.faceDown != null) s.faceDown!];
          final played = [for (final p in s.currentTrick) p.card];
          final w = s.currentTrick[trickWinnerIndex(played)].seat;
          if (legal.contains(const CallRevealMove()) &&
              hand.isNotEmpty &&
              hand.every((c) => c.suit == s.trumpSuit) &&
              Seats.team(w) != Seats.team(seat) &&
              played.fold<int>(0, (x, c) => x + c.points) >= 2) {
            cases++;
            final m = fastHard.choose(
                Engine.viewFor(s, seat), legal, Rng(seed * 997 + i));
            if (m is CallRevealMove) calls++;
          }
        }
        s = (Engine.apply(s, botAction(s, bots[seat])) as Accepted).state;
      }
    }
    expect(cases, greaterThanOrEqualTo(10));
    expect(calls / cases, greaterThanOrEqualTo(0.8),
        reason: 'called $calls of $cases');
  });

  test('sampled worlds are consistent with the view', () {
    const bots = [MediumBot(), MediumBot(), MediumBot(), MediumBot()];
    var checked = 0;
    var choseSeventh = false;
    final kinds = <TrumpChoice>{};
    for (var seed = 1; seed <= 40; seed++) {
      var s = Engine.newMatch(matchSeed: seed, firstDealer: seed % 4);
      for (var i = 0; i < 250 && s.phase != Phase.matchEnd; i++) {
        if (s.phase == Phase.play) {
          kinds.add(s.trumpChoice!);
          // Every seat's view, not just the seat on turn.
          for (var seat = 0; seat < 4; seat++) {
            final err = debugCheckSampledWorlds(
                Engine.viewFor(s, seat), Rng(seed * 1000 + i), 4);
            expect(err, isNull, reason: 'seed $seed step $i seat $seat: $err');
            checked++;
          }
        }
        var action = botAction(s, bots[s.turn!]);
        if (!choseSeventh && s.phase == Phase.trumpSelect) {
          // Guarantee coverage even when the policy never picks this option.
          action = GameAction(
            seat: action.seat,
            move: const ChooseTrumpMove(TrumpChoice.seventhCard),
            actionId: action.actionId,
            expectedVersion: action.expectedVersion,
          );
          choseSeventh = true;
        }
        s = (Engine.apply(s, action) as Accepted).state;
      }
    }
    expect(checked, greaterThan(5000));
    expect(kinds, contains(TrumpChoice.seventhCard));
  });

  test('HardBot is deterministic and only makes legal moves', () {
    const bots = [fastHard, MediumBot(), fastHard, EasyBot()];
    for (var seed = 1; seed <= 3; seed++) {
      final a = playOut(
          Engine.newMatch(matchSeed: seed, firstDealer: seed % 4), bots);
      final b = playOut(
          Engine.newMatch(matchSeed: seed, firstDealer: seed % 4), bots);
      expect(a.phase, Phase.matchEnd);
      expect(a.toJson(), b.toJson());
    }
  });

  test('HardBot uses all six trump options and calls for reveals', () {
    final choices = <TrumpChoice>{};
    var calls = 0;
    for (var seed = 1;
        seed <= 40 && (choices.length < 6 || calls == 0);
        seed++) {
      var s = Engine.newMatch(matchSeed: seed, firstDealer: seed % 4);
      const bots = [fastHard, fastHard, fastHard, fastHard];
      while (s.phase != Phase.matchEnd) {
        final a = botAction(s, bots[s.turn!]);
        if (a.move case ChooseTrumpMove(:final choice)) choices.add(choice);
        if (a.move is CallRevealMove) calls++;
        s = (Engine.apply(s, a) as Accepted).state;
      }
    }
    expect(calls, greaterThan(0));
    expect(choices, TrumpChoice.values.toSet(),
        reason: 'trump choices used: $choices');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('HardBot decisions are the same inside an isolate (as in the app)',
      () async {
    // The app runs HardBot through Isolate.run; the bot, the view and the
    // legal moves must all be sendable and give the same answers there.
    const bots = [fastHard, MediumBot(), fastHard, MediumBot()];
    var s = Engine.newMatch(matchSeed: 11, firstDealer: 2);
    var viaIsolate = 0;
    for (var i = 0; i < 300 && s.phase != Phase.matchEnd; i++) {
      final seat = s.turn!;
      final bot = bots[seat];
      final inline = botAction(s, bot);
      if (bot is HardBot && Engine.legalActions(s, seat).length > 1) {
        final view = Engine.viewFor(s, seat);
        final legal = Engine.legalActions(s, seat);
        final version = s.stateVersion, matchSeed = s.matchSeed;
        final move = await Isolate.run(
            () => bot.choose(view, legal, botRng(matchSeed, version, seat)));
        expect(move, inline.move, reason: 'step $i');
        // The whole state must be sendable too (the app may send it).
        final sent = await Isolate.run(() => botAction(s, bot).move);
        expect(sent, inline.move);
        viaIsolate++;
        if (viaIsolate >= 12) break;
      }
      s = (Engine.apply(s, inline) as Accepted).state;
    }
    expect(viaIsolate, 12);
  });

  test('HardBot team beats MediumBot team (seat-swapped matches)', () {
    // Seeds 900001+ were never used for tuning.
    var wins = 0, games = 0;
    for (var seed = 900001; seed <= 900020; seed++) {
      for (final hardTeam in [Teams.ns, Teams.ew]) {
        final bots = <Bot>[
          for (var s = 0; s < 4; s++)
            Seats.team(s) == hardTeam ? fastHard : const MediumBot(),
        ];
        final end = playOut(
            Engine.newMatch(matchSeed: seed, firstDealer: seed % 4), bots);
        games++;
        if (end.winnerTeam == hardTeam) wins++;
      }
    }
    print('HardBot (fast) won $wins / $games matches against MediumBot');
    expect(wins, greaterThanOrEqualTo(28));
  }, timeout: const Timeout(Duration(minutes: 5)));
}
