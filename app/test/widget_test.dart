import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/app.dart';
import 'package:twentynine/src/game/game_controller.dart';
import 'package:twentynine/src/game/providers.dart';
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/ui/six_score.dart';

import 'test_helpers.dart';

Widget seededApp(int seed) => ProviderScope(
  overrides: [
    ...testOverrides(MemoryLocalStore()),
    matchSeedProvider.overrideWithValue(seed),
  ],
  child: const TwentyNineApp(),
);

void main() {
  testWidgets('first launch opens the home screen with no login', (
    tester,
  ) async {
    setScreen(tester, portrait);
    await tester.pumpWidget(appWith(MemoryLocalStore()));
    await tester.pumpAndSettle();
    // Home is the game picker; nothing to continue.
    expect(find.byKey(const ValueKey('game-29')), findsOneWidget);
    expect(find.byKey(const ValueKey('game-poker')), findsOneWidget);
    expect(find.text('Continue match'), findsNothing);
    await open29Hub(tester);
    expect(find.text('New match vs bots'), findsOneWidget);
    expect(find.text('Continue match'), findsNothing);
  });

  testWidgets('new match → table → the human can bid or pass', (tester) async {
    setScreen(tester, portrait);
    final seed = List.generate(
      20,
      (i) => i + 1,
    ).firstWhere((seed) => Rng.derive([seed, 0xD]).nextInt(4) == Seats.west);
    await tester.pumpWidget(seededApp(seed));
    await tester.pumpAndSettle();
    await open29Hub(tester);
    await tester.tap(find.text('New match vs bots'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hard'));
    await tester.pump();
    await letBotsPlay(tester);
    expect(find.textContaining('Hand 1'), findsOneWidget);
    final container = containerOf(tester);
    final m = container.read(gameProvider).match!;
    expect(m.state.phase, Phase.auction);
    expect(m.state.turn, Seats.south);
    expect(find.text('Bid 16'), findsOneWidget);
    await tester.tap(find.text('Pass'));
    await tester.pump();
    await letBotsPlay(tester);
    final pass = container.read(gameProvider).match!.log.first;
    expect(pass.seat, Seats.south);
    expect(pass.move, const PassMove());
  });

  testWidgets('a saved match in progress opens straight on the table', (
    tester,
  ) async {
    setScreen(tester, portrait);
    // Dealer W -> South is the first holder and opens the bidding.
    final s = Engine.newMatch(matchSeed: 4, firstDealer: Seats.west);
    await tester.pumpWidget(appWith(MemoryLocalStore(), initial: saved(s)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hand 1 · Easy bots'), findsOneWidget);
    expect(find.text('Pass'), findsOneWidget);
    expect(find.text('Bid 16'), findsOneWidget);
    expect(find.textContaining('Hold'), findsNothing);
    expect(find.text('Open the bidding at 16, or pass'), findsOneWidget);
    expect(find.text('YOUR TURN'), findsOneWidget);
    // The stepper raises the bid; it stops at 28.
    await tester.tap(find.byTooltip('Higher'));
    await tester.pump();
    expect(find.text('Bid 17'), findsOneWidget);
    for (var i = 0; i < 15; i++) {
      await tester.tap(find.byTooltip('Higher'));
      await tester.pump();
    }
    expect(find.text('Bid 28'), findsOneWidget);
    await tester.tap(find.text('Bid 28'));
    await tester.pump();
    final m = containerOf(tester).read(gameProvider).match!;
    expect(m.log.first.move, const BidMove(28));
    await letBotsPlay(tester);
  });

  testWidgets('Hold is offered only to the holder', (tester) async {
    setScreen(tester, portrait);
    // Dealer W: S holder, E challenger. S 16, E 17 -> S may hold 17.
    var s = Engine.newMatch(matchSeed: 4, firstDealer: Seats.west);
    s = apply(s, Seats.south, const BidMove(16));
    s = apply(s, Seats.east, const BidMove(17));
    await tester.pumpWidget(appWith(MemoryLocalStore(), initial: saved(s)));
    await tester.pumpAndSettle();
    expect(find.text('Hold 17'), findsOneWidget);
    expect(find.text('Hold 17, or bid higher'), findsOneWidget);
  });

  testWidgets('a challenger gets no Hold button', (tester) async {
    setScreen(tester, portrait);
    // Dealer N: W holder, S challenger. W 16 -> S must bid higher or pass.
    var s = Engine.newMatch(matchSeed: 4, firstDealer: Seats.north);
    s = apply(s, Seats.west, const BidMove(16));
    await tester.pumpWidget(appWith(MemoryLocalStore(), initial: saved(s)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hold'), findsNothing);
    expect(find.text('Bid 17'), findsOneWidget);
    expect(find.text('Bid higher, or pass'), findsOneWidget);
    // West's opening bid shows in its bubble.
    expect(find.text('16'), findsOneWidget);
  });

  testWidgets('trump picker shows all 6 options; select then confirm', (
    tester,
  ) async {
    setScreen(tester, portrait);
    var s = Engine.newMatch(matchSeed: 4, firstDealer: Seats.west);
    s = apply(s, Seats.south, const BidMove(16));
    s = apply(s, Seats.east, const PassMove());
    s = apply(s, Seats.north, const PassMove());
    s = apply(s, Seats.west, const PassMove());
    expect(s.phase, Phase.trumpSelect);
    await tester.pumpWidget(appWith(MemoryLocalStore(), initial: saved(s)));
    await tester.pumpAndSettle();
    for (final label in [
      'Spades',
      'Hearts',
      'Diamonds',
      'Clubs',
      'JOKER',
      '7th\nCARD',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('Select an option'), findsOneWidget);
    await tester.tap(find.text('Hearts'));
    await tester.pump();
    await tester.tap(find.textContaining('Hearts trump'));
    await tester.pump();
    await letBotsPlay(tester);
    final m = containerOf(tester).read(gameProvider).match!;
    expect(m.state.trumpChoice, TrumpChoice.hearts);
  });

  testWidgets('sixes show the right pips for scores -6..+6', (tester) async {
    for (var score = -6; score <= 6; score++) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SixScore(score: score, label: 'Team'),
            ),
          ),
        ),
      );
      final sixes = tester.widgetList<SixCard>(find.byType(SixCard)).toList();
      final red = sixes.firstWhere((c) => c.red);
      final black = sixes.firstWhere((c) => !c.red);
      expect(red.shown, score > 0 ? score : 0, reason: 'score $score');
      expect(black.shown, score < 0 ? -score : 0, reason: 'score $score');
      final signed = score > 0 ? '+$score' : (score < 0 ? '−${-score}' : '0');
      expect(find.text(signed), findsOneWidget);
    }
  });

  for (final size in const [
    Size(360, 740),
    Size(412, 915),
    Size(740, 360),
    Size(915, 412),
    Size(360, 640),
    Size(740, 336),
  ]) {
    final name = size.width > size.height ? 'landscape' : 'portrait';
    testWidgets(
      'fixed matches render without layout errors, $name ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        setScreen(tester, size);
        for (final seed in [4, 29]) {
          await tester.pumpWidget(
            KeyedSubtree(key: ValueKey(seed), child: seededApp(seed)),
          );
          await tester.pumpAndSettle();
          await open29Hub(tester);
          await tester.tap(find.text('New match vs bots'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Easy'));
          await tester.pump();
          final container = containerOf(tester);
          final ctrl = container.read(gameProvider.notifier);
          var sawPlay = false, sawResult = false, finished = false;
          for (var step = 0; step < 4000; step++) {
            await tester.pump(const Duration(milliseconds: 5));
            final m = container.read(gameProvider).match!;
            if (m.state.phase == Phase.matchEnd && !m.awaitingHandAck) {
              finished = true;
              break;
            }
            if (m.awaitingHandAck) {
              sawResult = true;
              await tester.tap(find.text('Continue'));
              continue;
            }
            if (m.state.turn != m.humanSeat ||
                container.read(gameProvider).busy) {
              continue;
            }
            if (m.state.phase == Phase.play) sawPlay = true;
            if (m.state.phase == Phase.trumpSelect) {
              expect(find.text('JOKER'), findsOneWidget);
            }
            expect(
              await ctrl.play(botAction(m.state, const EasyBot()).move),
              isNull,
              reason: 'seed $seed, step $step',
            );
          }
          await tester.pump(const Duration(seconds: 1));
          expect(sawPlay, isTrue, reason: 'seed $seed');
          expect(sawResult, isTrue, reason: 'seed $seed');
          expect(finished, isTrue, reason: 'seed $seed reached the step cap');
          expect(find.textContaining('the match'), findsOneWidget); // won/lost
          expect(tester.takeException(), isNull, reason: 'seed $seed');
        }
      },
    );
  }

  testWidgets('hand result appears after a restart and Continue resumes play', (
    tester,
  ) async {
    setScreen(tester, portrait);
    var s = Engine.newMatch(matchSeed: 4, firstDealer: Seats.west);
    for (final seat in [Seats.south, Seats.east, Seats.north, Seats.west]) {
      s = apply(s, seat, const PassMove());
    }
    await tester.pumpWidget(appWith(MemoryLocalStore(), initial: saved(s)));
    await letBotsPlay(tester);
    expect(find.text('Everyone passed'), findsOneWidget);
    expect(find.textContaining('Hand 2 ·'), findsNothing);
    expect(find.byTooltip('Home'), findsNothing);
    final container = containerOf(tester);
    expect(
      container.read(gameProvider).match!.state.stateVersion,
      s.stateVersion,
      reason: 'bots wait while the result is showing',
    );
    await tester.tap(find.text('Continue'));
    await tester.pump();
    await letBotsPlay(tester);
    expect(find.text('Everyone passed'), findsNothing);
    expect(container.read(gameProvider).match!.acknowledgedHand, 1);
  });
}
