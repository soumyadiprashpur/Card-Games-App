import 'dart:async';

import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twentynine/src/game/game_controller.dart';
import 'package:twentynine/src/game/providers.dart';
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/persistence/saved_match.dart';

import 'test_helpers.dart';

ProviderContainer makeContainer(
  MemoryLocalStore store, {
  SavedMatch? initial,
}) => ProviderContainer(overrides: testOverrides(store, initial: initial));

/// Waits until the controller is idle: the bot loop has stopped (human turn,
/// hand result, end or error) and nothing is being saved.
Future<void> settle(ProviderContainer c) async {
  final ctrl = c.read(gameProvider.notifier);
  for (var i = 0; i < 10000; i++) {
    await ctrl.idle;
    // Let any follow-up work (a re-pump, the start-up microtask) begin.
    await Future<void>.delayed(Duration.zero);
    if (ctrl.isIdle) return;
  }
  fail('the controller never became idle');
}

/// The human (S) plays like a Medium bot, acknowledging every hand result.
Future<void> playWholeMatch(ProviderContainer c) async {
  final ctrl = c.read(gameProvider.notifier);
  for (var guard = 0; guard < 5000; guard++) {
    await settle(c);
    final m = c.read(gameProvider).match!;
    if (m.awaitingHandAck) {
      await ctrl.acknowledgeHand();
      continue;
    }
    if (m.state.phase == Phase.matchEnd) return;
    expect(
      m.state.turn,
      m.humanSeat,
      reason: 'bots stop only on the human turn',
    );
    final move = botAction(m.state, const MediumBot()).move;
    expect(await ctrl.play(move), isNull);
  }
  fail('match did not finish');
}

void main() {
  test(
    'new match: bots play until the human must act; every move is saved',
    () async {
      final store = MemoryLocalStore();
      final c = makeContainer(store);
      addTearDown(c.dispose);
      await c.read(gameProvider.notifier).newMatch(Difficulty.hard, seed: 11);
      await settle(c);
      final m = c.read(gameProvider).match!;
      expect(m.state.turn == Seats.south || m.awaitingHandAck, isTrue);
      final saved = await store.loadMatch();
      expect(saved!.state.toJson(), m.state.toJson(), reason: 'screen = disk');
      expect(saved.log.length, m.state.stateVersion);
    },
  );

  test(
    'illegal or out-of-turn human moves are refused without saving',
    () async {
      final store = MemoryLocalStore();
      final c = makeContainer(store);
      addTearDown(c.dispose);
      await c.read(gameProvider.notifier).newMatch(Difficulty.easy, seed: 3);
      await settle(c);
      final writes = store.matchWrites;
      final err = await c.read(gameProvider.notifier).play(const BidMove(15));
      expect(err, isNotNull);
      expect(store.matchWrites, writes);
    },
  );

  test('bots pause on a hand result until it is acknowledged', () async {
    final store = MemoryLocalStore();
    final c = makeContainer(store);
    addTearDown(c.dispose);
    final ctrl = c.read(gameProvider.notifier);
    await ctrl.newMatch(Difficulty.hard, seed: 21);
    // Play until the first hand result appears.
    for (
      var i = 0;
      i < 500 && !c.read(gameProvider).match!.awaitingHandAck;
      i++
    ) {
      await settle(c);
      final m = c.read(gameProvider).match!;
      if (m.awaitingHandAck) break;
      await ctrl.play(botAction(m.state, const MediumBot()).move);
    }
    final m = c.read(gameProvider).match!;
    expect(m.awaitingHandAck, isTrue);
    final version = m.state.stateVersion;
    await settle(c);
    expect(
      c.read(gameProvider).match!.state.stateVersion,
      version,
      reason: 'no bot move while the result is showing',
    );
    await ctrl.acknowledgeHand();
    expect(c.read(gameProvider).match!.awaitingHandAck, isFalse);
    expect(
      (await store.loadMatch())!.acknowledgedHand,
      m.state.lastHandResult!.handNumber,
    );
  });

  test('closing the app on the Hand Result screen brings it back', () async {
    final store = MemoryLocalStore();
    var c = makeContainer(store);
    final ctrl = c.read(gameProvider.notifier);
    await ctrl.newMatch(Difficulty.hard, seed: 21);
    while (!c.read(gameProvider).match!.awaitingHandAck) {
      await settle(c);
      final m = c.read(gameProvider).match!;
      if (m.awaitingHandAck) break;
      await ctrl.play(botAction(m.state, const MediumBot()).move);
    }
    final before = c.read(gameProvider).match!;
    c.dispose(); // app killed

    final reloaded = await store.loadMatch();
    c = makeContainer(store, initial: reloaded);
    addTearDown(c.dispose);
    await settle(c);
    final after = c.read(gameProvider).match!;
    expect(after.awaitingHandAck, isTrue);
    expect(
      after.state.stateVersion,
      before.state.stateVersion,
      reason: 'no bot move happened after reopening',
    );
  });

  test('full match to the end; stats recorded exactly once', () async {
    final store = MemoryLocalStore();
    final c = makeContainer(store);
    addTearDown(c.dispose);
    await c.read(gameProvider.notifier).newMatch(Difficulty.hard, seed: 5);
    await playWholeMatch(c);
    final m = c.read(gameProvider).match!;
    expect(m.state.phase, Phase.matchEnd);
    expect(m.statsRecorded, isTrue);
    final stats = c.read(statsProvider);
    expect(stats.matchesPlayed, 1);
    expect(store.stats.matchesPlayed, 1);
    expect(stats.contractsBid, greaterThanOrEqualTo(stats.contractsMade));
  });

  test('Skip fast-forwards to the end of the hand once allowed', () async {
    final store = MemoryLocalStore();
    final c = makeContainer(store);
    addTearDown(c.dispose);
    final ctrl = c.read(gameProvider.notifier);
    await ctrl.newMatch(Difficulty.hard, seed: 8);
    var skipped = 0;
    for (var guard = 0; guard < 3000 && skipped < 3; guard++) {
      await settle(c);
      final m = c.read(gameProvider).match!;
      if (m.state.phase == Phase.matchEnd) break;
      if (m.awaitingHandAck) {
        await ctrl.acknowledgeHand();
        continue;
      }
      if (ctrl.canSkip) {
        final hand = m.state.handNumber;
        expect(Engine.canSkip(m.state), isTrue);
        await ctrl.skipToHandEnd();
        final after = c.read(gameProvider).match!;
        expect(
          after.state.handNumber > hand || after.state.phase == Phase.matchEnd,
          isTrue,
        );
        expect(
          after.awaitingHandAck,
          isTrue,
          reason: 'result shown after skipping',
        );
        expect(after.state.lastHandResult!.handNumber, hand);
        expect((await store.loadMatch())!.state.toJson(), after.state.toJson());
        skipped++;
        continue;
      }
      await ctrl.play(botAction(m.state, const MediumBot()).move);
    }
    expect(skipped, greaterThan(0), reason: 'Skip was offered at least once');
  });

  test(
    'Skip keeps inputs locked while the first move is being chosen',
    () async {
      var start = Engine.newMatch(matchSeed: 8, firstDealer: Seats.west);
      for (
        var i = 0;
        i < 1000 && !(start.turn == Seats.south && Engine.canSkip(start));
        i++
      ) {
        start = step(start, const MediumBot());
      }
      expect(start.turn, Seats.south);
      expect(Engine.canSkip(start), isTrue);

      final store = MemoryLocalStore();
      final firstMove = Completer<GameAction>();
      var calls = 0;
      final container = ProviderContainer(
        overrides: testOverrides(
          store,
          initial: saved(start, acknowledgedHand: start.handNumber - 1),
          thinker: (s, bot) =>
              ++calls == 1 ? firstMove.future : fastThinker(s, bot),
        ),
      );
      addTearDown(container.dispose);
      final controller = container.read(gameProvider.notifier);
      final skipping = controller.skipToHandEnd();
      expect(container.read(gameProvider).busy, isTrue);
      expect(
        await controller.play(botAction(start, const MediumBot()).move),
        'Please wait.',
      );
      await controller.skipToHandEnd();
      expect(calls, 1);
      expect(store.matchWrites, 0);

      firstMove.complete(botAction(start, const MediumBot()));
      await skipping;
      final session = container.read(gameProvider);
      expect(session.busy, isFalse);
      expect(session.match!.awaitingHandAck, isTrue);
    },
  );

  test('resume after being killed mid-hand continues identically', () async {
    // Uninterrupted run.
    final storeA = MemoryLocalStore();
    final a = makeContainer(storeA);
    addTearDown(a.dispose);
    await a.read(gameProvider.notifier).newMatch(Difficulty.easy, seed: 99);
    await playWholeMatch(a);

    // Same match, killed and reloaded several times.
    final storeB = MemoryLocalStore();
    var b = makeContainer(storeB);
    await b.read(gameProvider.notifier).newMatch(Difficulty.easy, seed: 99);
    for (var restarts = 0; restarts < 5; restarts++) {
      for (var k = 0; k < 7; k++) {
        await settle(b);
        final m = b.read(gameProvider).match!;
        if (m.state.phase == Phase.matchEnd) break;
        if (m.awaitingHandAck) {
          await b.read(gameProvider.notifier).acknowledgeHand();
        } else {
          await b
              .read(gameProvider.notifier)
              .play(botAction(m.state, const MediumBot()).move);
        }
      }
      b.dispose();
      b = makeContainer(storeB, initial: await storeB.loadMatch());
    }
    addTearDown(b.dispose);
    await playWholeMatch(b);
    expect(
      b.read(gameProvider).match!.state.toJson(),
      a.read(gameProvider).match!.state.toJson(),
    );
  });
}
