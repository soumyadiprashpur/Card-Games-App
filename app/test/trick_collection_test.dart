import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Size;
import 'package:twentynine/src/game/game_controller.dart';
import 'package:twentynine/src/game/providers.dart';
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/ui/trick_area.dart';

import 'test_helpers.dart';

/// A real, legally played hand with a human card to close the target trick.
(MatchState, Move) closingPlay(int trickNumber) {
  const human = Seats.south;
  for (var seed = 1; seed < 100; seed++) {
    var state = Engine.newMatch(matchSeed: seed, firstDealer: Seats.west);
    final hand = state.handNumber;
    while (state.handNumber == hand && state.phase != Phase.matchEnd) {
      final move = botAction(state, const MediumBot()).move;
      final next = apply(state, state.turn!, move);
      if (state.phase == Phase.play &&
          state.trickNumber == trickNumber &&
          state.currentTrick.length == 3 &&
          state.turn == human &&
          move is PlayCardMove &&
          (trickNumber == 8 || next.turn == human)) {
        return (state, move);
      }
      state = next;
    }
  }
  fail('Could not find a closing human move for trick $trickNumber');
}

/// A human card that closes a trick (1-7) won by a bot, so a bot leads next.
(MatchState, Move) closingPlayBotLeadsNext() {
  const human = Seats.south;
  for (var seed = 1; seed < 200; seed++) {
    var state = Engine.newMatch(matchSeed: seed, firstDealer: Seats.west);
    final hand = state.handNumber;
    while (state.handNumber == hand && state.phase != Phase.matchEnd) {
      final move = botAction(state, const MediumBot()).move;
      final next = apply(state, state.turn!, move);
      if (state.phase == Phase.play &&
          state.trickNumber < 8 &&
          state.currentTrick.length == 3 &&
          state.turn == human &&
          move is PlayCardMove &&
          next.turn != human &&
          !next.trumpRevealed &&
          state.trumpRevealed == next.trumpRevealed) {
        return (state, move);
      }
      state = next;
    }
  }
  fail('Could not find a trick closed by the human and won by a bot');
}

void main() {
  // The app's real collection timing, not a copy of its value.
  const pause = trickCollectionDuration;

  test('the collection pause covers the whole trick animation', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(trickPauseProvider), trickCollectionDuration);
    expect(
      trickCollectionDuration,
      greaterThan(trickHoldDuration + trickSlideDuration),
    );
  });

  // Device check item 22: the bot delay overlaps the collection, so the
  // next bot card comes after max(collection, delay), not their sum.
  for (final botDelay in const [
    Duration(milliseconds: 800),
    Duration(milliseconds: 1200),
  ]) {
    testWidgets('after a trick the next bot waits max(collection, '
        '${botDelay.inMilliseconds} ms), not the sum', (tester) async {
      final (start, move) = closingPlayBotLeadsNext();
      final c = ProviderContainer(
        overrides: testOverrides(
          MemoryLocalStore(),
          initial: saved(start),
          trickPause: trickCollectionDuration,
          botDelay: botDelay,
        ),
      );
      addTearDown(c.dispose);
      final ctrl = c.read(gameProvider.notifier);
      await tester.pump();
      final v = start.stateVersion;

      final played = ctrl.play(move);
      await tester.pump();
      expect(c.read(gameProvider).match!.state.stateVersion, v + 1);
      expect(c.read(gameProvider).collectingState, isNotNull);

      final wait = botDelay > trickCollectionDuration
          ? botDelay
          : trickCollectionDuration;
      // Just before: the collection (or delay) is still running.
      await tester.pump(wait - const Duration(milliseconds: 20));
      expect(c.read(gameProvider).match!.state.stateVersion, v + 1);
      // Just after: the collection has finished and the bot has played,
      // well before collection + delay.
      await tester.pump(const Duration(milliseconds: 40));
      expect(await played, isNull);
      expect(c.read(gameProvider).collectingState, isNull);
      expect(
        c.read(gameProvider).match!.state.stateVersion,
        greaterThan(v + 1),
      );
      // Stop the bot loop and flush its remaining timers.
      ctrl.setPaused(true);
      await tester.pump(const Duration(seconds: 5));
    });
  }

  testWidgets('the next player and trick wait for collection', (tester) async {
    setScreen(tester, portrait);
    final (start, move) = closingPlay(1);
    await tester.pumpWidget(
      appWith(MemoryLocalStore(), initial: saved(start), trickPause: pause),
    );
    await tester.pumpAndSettle();
    final controller = containerOf(tester).read(gameProvider.notifier);
    expect(find.text('YOUR TURN'), findsOneWidget);

    final played = controller.play(move);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('YOUR TURN'), findsNothing);
    expect(find.text('Trick 1 of 8'), findsOneWidget);
    expect(find.textContaining('You won ·'), findsOneWidget);
    expect(await controller.play(move), 'Please wait.');

    await tester.pump(pause);
    expect(await played, isNull);
    expect(find.text('YOUR TURN'), findsOneWidget);
    expect(find.text('Trick 2 of 8'), findsOneWidget);
  });

  for (final size in [portrait, const Size(740, 360)]) {
    testWidgets('the final trick collects before the result at $size', (
      tester,
    ) async {
      setScreen(tester, size);
      final (start, move) = closingPlay(8);
      await tester.pumpWidget(
        appWith(MemoryLocalStore(), initial: saved(start), trickPause: pause),
      );
      await tester.pumpAndSettle();
      final controller = containerOf(tester).read(gameProvider.notifier);

      final played = controller.play(move);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final animation = tester.widget<TrickArea>(find.byType(TrickArea));
      expect(animation.collectingTrick!.cards, hasLength(4));
      expect(find.text('Trick 8 of 8'), findsOneWidget);
      expect(find.text('Continue'), findsNothing);
      expect(find.textContaining('Hand 2 ·'), findsNothing);

      await tester.pump(pause);
      expect(await played, isNull);
      expect(find.text('Continue'), findsOneWidget);
      expect(find.textContaining('Hand 2 ·'), findsNothing);
      expect(find.byType(TrickArea), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
