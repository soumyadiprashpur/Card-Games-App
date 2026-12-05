// The poker table's widgets from a hand-made model: legal buttons only, the
// raise slider and presets, the result panel (one or several hands), and
// the bust and match-end panels.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Card;
import 'package:poker_engine/poker_engine.dart';
import 'package:twentynine/src/poker/poker_table_model.dart';
import 'package:twentynine/src/poker/poker_text.dart';

import 'poker_support.dart';

Finder byKey(String k) => find.byKey(ValueKey(k));

/// A position where seat 0 may check (big blind after everyone called).
PokerState canCheckState() {
  var s = newPokerMatch(6, seed: 3);
  for (var i = 0; i < 2000; i++) {
    if (s.turn == 0 && PokerEngine.legalActions(s, 0).canCheck) return s;
    s = applyPoker(s, pokerBotAction(s, const CallingStationPokerBot()).move);
  }
  fail('no check position');
}

/// A position where seat 0 faces a bet and may raise.
PokerState facingBetState() {
  final s = facingCalls(6);
  expect(PokerEngine.legalActions(s, 0).raise, isNotNull);
  return s;
}

String raiseLabel(WidgetTester tester) => tester
    .widget<Text>(
      find.descendant(
        of: byKey('poker-raise-confirm'),
        matching: find.byType(Text),
      ),
    )
    .data!;

void main() {
  group('action bar', () {
    testWidgets('no Fold when you can check', (tester) async {
      final s = canCheckState();
      await pumpTable(tester, modelOf(s));
      expect(byKey('poker-action-check'), findsOneWidget);
      expect(byKey('poker-action-fold'), findsNothing);
      expect(byKey('poker-action-call'), findsNothing);
      final l = PokerEngine.legalActions(s, 0);
      expect(
        byKey('poker-action-raise'),
        l.raise != null ? findsOneWidget : findsNothing,
      );
    });

    testWidgets('facing a bet: Fold, "Call N" and Raise', (tester) async {
      final s = facingBetState();
      final l = PokerEngine.legalActions(s, 0);
      final commands = await pumpTable(tester, modelOf(s));
      expect(byKey('poker-action-fold'), findsOneWidget);
      expect(byKey('poker-action-check'), findsNothing);
      expect(find.text('Call ${chips(l.callAmount)}'), findsOneWidget);
      expect(find.text('Raise'), findsOneWidget);
      await tester.tap(byKey('poker-action-call'));
      await tester.pump();
      expect(commands.moves, [const CallMove()]);
      await tester.tap(byKey('poker-action-fold'));
      await tester.pump();
      expect(commands.moves.last, const FoldMove());
    });

    testWidgets('not my turn: no buttons, "Waiting for <name>…"', (
      tester,
    ) async {
      final s = facingBetState();
      // The same position seen from a seat that isn't on turn.
      final me = (s.turn! + 1) % 6;
      await pumpTable(tester, modelOf(s, me: me));
      for (final k in ['fold', 'check', 'call', 'raise', 'allin']) {
        expect(byKey('poker-action-$k'), findsNothing);
      }
      expect(
        find.text('Waiting for ${longNames(6, me: me)[s.turn!]}…'),
        findsOneWidget,
      );
    });

    testWidgets('offline, my turn without buttons: "Your turn"', (
      tester,
    ) async {
      final s = facingBetState();
      final view = PokerEngine.viewFor(s, s.turn!);
      // No online extras above the table: the plain text.
      await pumpTable(
        tester,
        PokerTableModel(
          view: view,
          names: longNames(6, me: s.turn!),
          legal: PokerLegalActions.none,
          busy: true,
        ),
      );
      expect(byKey('poker-action-call'), findsNothing);
      expect(find.text('Your turn'), findsOneWidget);
      expect(find.text('A bot is playing for you…'), findsNothing);
    });

    testWidgets('a refused move is shown in a SnackBar', (tester) async {
      final commands = await pumpTable(tester, modelOf(facingBetState()));
      commands.refuseWith = 'It is not your turn.';
      await tester.tap(byKey('poker-action-call'));
      await tester.pump();
      expect(find.text('It is not your turn.'), findsOneWidget);
    });

    testWidgets('busy: buttons are disabled', (tester) async {
      final s = facingBetState();
      final view = PokerEngine.viewFor(s, 0);
      await pumpTable(
        tester,
        PokerTableModel(
          view: view,
          names: longNames(6),
          legal: view.legal,
          busy: true,
        ),
      );
      final b = tester.widget<FilledButton>(
        find.descendant(
          of: byKey('poker-action-call'),
          matching: find.byType(FilledButton),
        ),
      );
      expect(b.onPressed, isNull);
    });

    testWidgets('the error banner replaces the actions; Retry', (tester) async {
      final commands = await pumpTable(
        tester,
        modelOf(facingBetState(), error: 'Could not save. Please try again.'),
      );
      expect(byKey('poker-action-call'), findsNothing);
      expect(find.text('Could not save. Please try again.'), findsOneWidget);
      await tester.tap(byKey('poker-retry'));
      expect(commands.retries, 1);
    });
  });

  group('raise panel', () {
    testWidgets('the slider covers exactly the legal range', (tester) async {
      final s = facingBetState();
      final r = PokerEngine.legalActions(s, 0).raise!;
      await pumpTable(tester, modelOf(s));
      await tester.tap(byKey('poker-action-raise'));
      await tester.pumpAndSettle();
      final slider = tester.widget<Slider>(byKey('poker-raise-slider'));
      expect(slider.min, r.min.toDouble());
      expect(slider.max, r.max.toDouble());
      expect(raiseLabel(tester), 'Raise to ${chips(r.min)}');

      // Dragging past either end stays inside the range.
      final rect = tester.getRect(byKey('poker-raise-slider'));
      await tester.dragFrom(
        rect.centerLeft + const Offset(30, 0),
        Offset(rect.width * 2, 0),
      );
      await tester.pumpAndSettle();
      expect(raiseLabel(tester), 'All-in ${chips(r.max)}');
      await tester.dragFrom(
        rect.centerRight - const Offset(30, 0),
        Offset(-rect.width * 2, 0),
      );
      await tester.pumpAndSettle();
      expect(raiseLabel(tester), 'Raise to ${chips(r.min)}');
    });

    testWidgets('presets set the amount; confirm sends that raise', (
      tester,
    ) async {
      final s = facingBetState();
      final l = PokerEngine.legalActions(s, 0);
      final commands = await pumpTable(tester, modelOf(s));
      await tester.tap(byKey('poker-action-raise'));
      await tester.pumpAndSettle();
      for (final p in l.presets) {
        expect(byKey('poker-preset-${p.kind.name}'), findsOneWidget);
      }
      expect(find.text('½ Pot'), findsOneWidget);
      expect(find.text('¾ Pot'), findsOneWidget);
      expect(find.text('Pot'), findsOneWidget);
      expect(find.text('All-in'), findsOneWidget);

      final pot = l.presets.firstWhere((p) => p.kind == RaisePresetKind.pot);
      await tester.tap(byKey('poker-preset-pot'));
      await tester.pump();
      final allIn = pot.amountTo >= l.allInTo;
      expect(
        raiseLabel(tester),
        allIn
            ? 'All-in ${chips(pot.amountTo)}'
            : 'Raise to ${chips(pot.amountTo)}',
      );
      await tester.tap(byKey('poker-raise-confirm'));
      await tester.pump();
      expect(commands.moves.single, allIn ? const AllInMove() : pot.move);

      await tester.tap(byKey('poker-preset-allIn'));
      await tester.pump();
      expect(raiseLabel(tester), 'All-in ${chips(l.allInTo)}');
      await tester.tap(byKey('poker-raise-confirm'));
      await tester.pump();
      expect(commands.moves.last, const AllInMove());
    });

    testWidgets('Back closes the panel', (tester) async {
      await pumpTable(tester, modelOf(facingBetState()));
      await tester.tap(byKey('poker-action-raise'));
      await tester.pumpAndSettle();
      await tester.tap(byKey('poker-raise-cancel'));
      await tester.pumpAndSettle();
      expect(byKey('poker-raise-panel'), findsNothing);
      expect(byKey('poker-action-fold'), findsOneWidget);
    });

    testWidgets('a bet (not a raise) reads "Bet N"', (tester) async {
      var s = newPokerMatch(2, seed: 4);
      for (var i = 0; i < 500; i++) {
        final l = PokerEngine.legalActions(s, 0);
        if (s.turn == 0 && l.raise?.kind == RaiseKind.bet) break;
        s = applyPoker(
          s,
          pokerBotAction(s, const CallingStationPokerBot()).move,
        );
      }
      final r = PokerEngine.legalActions(s, 0).raise!;
      expect(r.kind, RaiseKind.bet);
      await pumpTable(tester, modelOf(s));
      expect(find.text('Bet'), findsOneWidget);
      await tester.tap(byKey('poker-action-raise'));
      await tester.pumpAndSettle();
      expect(raiseLabel(tester), 'Bet ${chips(r.min)}');
    });
  });

  group('hand results', () {
    test('result lines: winner, amount, hand; splits and side pots', () {
      String name(int s) => ['You', 'Rahul', 'Asha', 'Ravi'][s];
      PokerHandResult result(List<PotResult> pots, {bool fold = false}) =>
          PokerHandResult(
            handNumber: 12,
            board: pokerCards('AS KS 7S 2D 3C'),
            endedByFold: fold,
            pots: pots,
            shown: const [],
            contributed: const [170, 170, 0, 0],
            payouts: const [340, 0, 0, 0],
            stacksAfter: const [1170, 830, 1000, 1000],
            bustedSeats: const [],
          );
      expect(
        handResultLines(
          result([
            PotResult(
              amount: 340,
              eligible: const [0, 1],
              winners: const [0],
              shares: const [340],
              handDescription: 'Flush, Ace high',
            ),
          ]),
          name,
          (_) => null,
        ),
        ['You win 340 with a Flush, Ace high'],
      );
      expect(
        handResultLines(
          result([
            PotResult(
              amount: 400,
              eligible: const [0, 1, 2],
              winners: const [1],
              shares: const [400],
              handDescription: 'Two pair, Kings and 9s',
            ),
            PotResult(
              amount: 601,
              eligible: const [0, 2],
              winners: const [0, 2],
              shares: const [301, 300],
              handDescription: 'Straight, 9 high',
            ),
          ]),
          name,
          (_) => null,
        ),
        [
          'Main pot: Rahul wins 400 with Two pair, Kings and 9s',
          'Side pot: You and Asha split 601 (301 / 300) with a Straight, 9 high',
        ],
      );
      expect(
        handResultLines(
          result([
            PotResult(
              amount: 30,
              eligible: const [3],
              winners: const [3],
              shares: const [30],
              handDescription: null,
            ),
          ], fold: true),
          name,
          (_) => null,
        ),
        ['Ravi wins 30', 'Everyone else folded.'],
      );
    });

    testWidgets('the banner shows the winner, the hand and showdown cards', (
      tester,
    ) async {
      final s = stateWithFreshResult(6);
      final r = s.recentHandResults.single;
      final names = longNames(6);
      final commands = await pumpTable(
        tester,
        modelOf(s, pending: [r], names: names),
      );
      expect(byKey('poker-result'), findsOneWidget);
      expect(find.text('Hand ${r.handNumber}'), findsOneWidget);
      final lines = handResultLines(r, (x) => names[x], (_) => null);
      final first = r.pots.first;
      expect(lines.first, contains(names[first.winners.first]));
      expect(lines.first, contains(chips(first.amount)));
      expect(lines.first, contains(first.handDescription!));
      expect(find.text(lines.first), findsOneWidget);
      // Showdown cards are on the plates of the players who showed.
      for (final h in r.shown) {
        if (h.seat == 0) continue;
        expect(byKey('poker-shown-${h.seat}'), findsOneWidget);
      }
      // The board is the finished hand's.
      for (final c in r.board) {
        expect(byKey('board-${c.code}'), findsOneWidget);
      }
      // No action buttons while the result is up.
      expect(byKey('poker-action-call'), findsNothing);
      expect(byKey('poker-action-check'), findsNothing);
      await tester.tap(byKey('poker-result-continue'));
      await tester.pumpAndSettle();
      expect(commands.continues, 1);
      expect(byKey('poker-result'), findsNothing);
    });

    testWidgets('several results are shown one after another, in order', (
      tester,
    ) async {
      final a = stateWithFreshResult(
        6,
        showdown: false,
        seed: 11,
      ).recentHandResults.single;
      final b = stateWithFreshResult(
        6,
        showdown: true,
        seed: 12,
      ).recentHandResults.single;
      final s = newPokerMatch(6);
      await pumpTable(tester, modelOf(s, pending: [a, b]));
      expect(find.text('Hand ${a.handNumber} (1 of 2)'), findsOneWidget);
      await tester.tap(byKey('poker-result-continue'));
      await tester.pumpAndSettle();
      expect(find.text('Hand ${b.handNumber}'), findsOneWidget);
      await tester.tap(byKey('poker-result-continue'));
      await tester.pumpAndSettle();
      expect(byKey('poker-result'), findsNothing);
    });
  });

  group('match panels', () {
    testWidgets('you busted: "You finished Nth" with three choices', (
      tester,
    ) async {
      final s = playPokerUntil(
        newPokerMatch(6, seed: 8),
        (x) => x.bustOrder.isNotEmpty && x.recentHandResults.isEmpty,
      );
      expect(s.phase, isNot(PokerPhase.matchEnd));
      final me = s.bustOrder.first;
      final commands = await pumpTable(tester, modelOf(s, me: me));
      expect(byKey('poker-bust'), findsOneWidget);
      expect(find.text('You finished 6th'), findsOneWidget);
      expect(byKey('poker-play-again'), findsOneWidget);
      expect(byKey('poker-watch'), findsOneWidget);
      expect(byKey('poker-leave-home'), findsOneWidget);
      await tester.tap(byKey('poker-watch'));
      expect(commands.watches, 1);
      await tester.tap(byKey('poker-play-again'));
      expect(commands.newMatches, 1);
      await tester.tap(byKey('poker-leave-home'));
      expect(commands.leaves, [true]);
    });

    testWidgets('watching: no bust panel, a watching bar', (tester) async {
      final s = playPokerUntil(
        newPokerMatch(6, seed: 8),
        (x) => x.bustOrder.isNotEmpty && x.recentHandResults.isEmpty,
      );
      await pumpTable(
        tester,
        modelOf(s, me: s.bustOrder.first, watching: true),
      );
      expect(byKey('poker-bust'), findsNothing);
      expect(byKey('poker-watching'), findsOneWidget);
    });

    testWidgets('you won: "You won the table!"', (tester) async {
      final s = playPokerUntil(newPokerMatch(3, seed: 2), (_) => false);
      expect(s.phase, PokerPhase.matchEnd);
      final commands = await pumpTable(tester, modelOf(s, me: s.winner!));
      expect(byKey('poker-win'), findsOneWidget);
      expect(find.text('You won the table!'), findsOneWidget);
      await tester.tap(byKey('poker-play-again'));
      expect(commands.newMatches, 1);
    });

    testWidgets('someone else won: their name and my place', (tester) async {
      final s = playPokerUntil(newPokerMatch(3, seed: 2), (_) => false);
      final me = s.bustOrder.last; // 2nd place
      final names = longNames(3, me: me);
      await pumpTable(tester, modelOf(s, me: me, names: names));
      expect(byKey('poker-match-end'), findsOneWidget);
      expect(find.text('${names[s.winner!]} won the table'), findsOneWidget);
      expect(find.text('You finished 2nd.'), findsOneWidget);
    });
  });

  group('plates', () {
    testWidgets('markers, bets and the turn highlight', (tester) async {
      final s = facingBetState();
      await pumpTable(tester, modelOf(s));
      expect(find.byKey(const ValueKey('marker-D')), findsOneWidget);
      expect(find.byKey(const ValueKey('marker-SB')), findsOneWidget);
      expect(find.byKey(const ValueKey('marker-BB')), findsOneWidget);
      for (var seat = 1; seat < 6; seat++) {
        if (s.committed[seat] > 0) {
          expect(
            byKey('poker-bet-$seat'),
            findsOneWidget,
            reason: 'seat $seat',
          );
        }
      }
      expect(find.text('Hand 1 · Blinds 10/20'), findsOneWidget);
      expect(find.text('next level in 10 hands · Easy bots'), findsOneWidget);
    });
  });
}
