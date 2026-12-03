import 'package:engine_29/engine_29.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Size;
import 'package:twentynine/src/game/game_controller.dart';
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

void main() {
  const pause = Duration(milliseconds: 950);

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
