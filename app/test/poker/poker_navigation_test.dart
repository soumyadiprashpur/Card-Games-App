// Getting to the poker table and back: from the poker hub, "Continue
// poker" on Home, the new-match confirmation, the Rules button, and bots
// pausing off the table.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Card;
import 'package:poker_engine/poker_engine.dart';
import 'package:twentynine/src/poker/poker_controller.dart';
import 'package:twentynine/src/poker/poker_routes.dart';
import 'package:twentynine/src/poker/poker_store.dart';

import '../test_helpers.dart';
import 'poker_support.dart';

Finder byKey(String k) => find.byKey(ValueKey(k));

String location(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first))
        .routerDelegate
        .currentConfiguration
        .uri
        .toString();

Future<void> tap(WidgetTester tester, String key) async {
  await tester.tap(byKey(key));
  await tester.pumpAndSettle();
}

ProviderContainer container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));

Future<void> pumpPoker(WidgetTester tester, PokerStore store) async {
  setScreen(tester, const Size(412, 915));
  await tester.pumpWidget(pokerApp(store));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('poker hub -> Play with bots -> the table, my turn comes', (
    tester,
  ) async {
    await pumpPoker(tester, MemoryPokerStore());
    expect(byKey('continue-poker'), findsNothing);
    await tap(tester, 'game-poker');
    await tap(tester, 'poker-play-bots');
    await tap(tester, 'poker-difficulty-easy');
    expect(location(tester), PokerRoutes.table);
    // The bots play instantly up to my turn.
    final m = container(tester).read(pokerProvider).match!;
    expect(m.state.turn, 0);
    expect(m.state.config.seats, 6);
    expect(
      byKey('poker-action-call').evaluate().isNotEmpty ||
          byKey('poker-action-check').evaluate().isNotEmpty,
      isTrue,
    );
    expect(byKey('poker-hole-cards'), findsOneWidget);
    // Play a move through the UI.
    final version = m.state.stateVersion;
    await tap(
      tester,
      byKey('poker-action-call').evaluate().isNotEmpty
          ? 'poker-action-call'
          : 'poker-action-check',
    );
    expect(
      container(tester).read(pokerProvider).match!.state.stateVersion,
      greaterThan(version),
    );
  });

  testWidgets('Continue poker on Home opens the saved match', (tester) async {
    final s = facingCalls(6);
    final store = MemoryPokerStore(savedPoker(s));
    await pumpPoker(tester, store);
    expect(location(tester), '/');
    expect(byKey('continue-poker'), findsOneWidget);
    expect(find.text('Continue poker'), findsOneWidget);
    await tap(tester, 'continue-poker');
    expect(location(tester), PokerRoutes.table);
    expect(find.text('Hand ${s.handNumber} · Blinds 10/20'), findsOneWidget);
    expect(byKey('poker-action-call'), findsOneWidget);
    // Also at the top of the poker hub.
    await tap(tester, 'poker-back');
    expect(location(tester), PokerRoutes.hub);
    expect(byKey('continue-poker'), findsOneWidget);
  });

  testWidgets('a new match over a saved one asks first', (tester) async {
    final s = facingCalls(6);
    final store = MemoryPokerStore(savedPoker(s));
    await pumpPoker(tester, store);
    final before = container(tester).read(pokerProvider).match!.matchId;

    await tap(tester, 'game-poker');
    await tap(tester, 'poker-play-bots');
    await tap(tester, 'poker-difficulty-hard');
    expect(find.text('Start a new match?'), findsOneWidget);
    await tap(tester, 'poker-keep-match');
    expect(location(tester), PokerRoutes.table);
    expect(container(tester).read(pokerProvider).match!.matchId, before);

    await tap(tester, 'poker-back');
    await tap(tester, 'poker-play-bots');
    await tap(tester, 'poker-difficulty-hard');
    await tap(tester, 'poker-confirm-new-match');
    expect(location(tester), PokerRoutes.table);
    final m = container(tester).read(pokerProvider).match!;
    expect(m.matchId, isNot(before));
    expect(m.difficulty, PokerDifficulty.hard);
    expect(find.textContaining('Hard bots'), findsOneWidget);
  });

  testWidgets('Rules from the table and back; bots pause off the table', (
    tester,
  ) async {
    final s = facingCalls(6);
    await pumpPoker(tester, MemoryPokerStore(savedPoker(s)));
    await tap(tester, 'continue-poker');
    final ctrl = container(tester).read(pokerProvider.notifier);
    expect(ctrl.paused, isFalse);
    await tap(tester, 'poker-rules-button');
    // Pushed over the table, so Back returns to it.
    expect(find.text('Poker rules'), findsOneWidget);
    expect(byKey('poker-hand-ranking'), findsOneWidget);
    expect(ctrl.paused, isTrue);
    await tap(tester, 'hub-back');
    expect(location(tester), PokerRoutes.table);
    expect(ctrl.paused, isFalse);
    await tap(tester, 'poker-home');
    expect(location(tester), '/');
    expect(ctrl.paused, isTrue);
  });

  testWidgets('the rules screen lists every hand category', (tester) async {
    await pumpPoker(tester, MemoryPokerStore());
    await tap(tester, 'game-poker');
    await tap(tester, 'poker-rules');
    for (final name in [
      'Royal flush',
      'Straight flush',
      'Four of a kind',
      'Full house',
      'Flush',
      'Straight',
      'Three of a kind',
      'Two pair',
      'One pair',
      'High card',
    ]) {
      expect(find.textContaining(name), findsWidgets, reason: name);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a finished, seen match offers no Continue', (tester) async {
    final s = playPokerUntil(newPokerMatch(3, seed: 2), (_) => false);
    expect(s.phase, PokerPhase.matchEnd);
    final saved = savedPoker(s, acknowledgedHand: s.lastHandResult!.handNumber);
    await pumpPoker(tester, MemoryPokerStore(saved));
    expect(byKey('continue-poker'), findsNothing);
  });
}
