// Table and Home widgets not covered elsewhere (gap review item 18): error
// banner, busy buttons, Home after a finished match, Reveal button size,
// plates vs won piles, bid bubbles, header points, Skip, hand card sizes,
// and the text helpers behind them.
import 'dart:async';

import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/game/game_controller.dart';
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/persistence/saved_match.dart';
import 'package:twentynine/src/ui/hand_view.dart';
import 'package:twentynine/src/ui/hub/twenty_nine_hub.dart';
import 'package:twentynine/src/ui/last_trick.dart';
import 'package:twentynine/src/ui/playing_card.dart';
import 'package:twentynine/src/ui/table_text.dart';
import 'package:twentynine/src/ui/theme.dart';

import 'test_helpers.dart';
import 'ui_states.dart';

/// A store whose match saves wait for [release] while [hold] is set.
class HeldStore extends MemoryLocalStore {
  bool hold = false;
  final _waiting = <Completer<void>>[];

  void release() {
    hold = false;
    for (final c in _waiting) {
      c.complete();
    }
    _waiting.clear();
  }

  @override
  Future<void> saveMatch(SavedMatch match) async {
    if (hold) {
      final c = Completer<void>();
      _waiting.add(c);
      await c.future;
    }
    await super.saveMatch(match);
  }
}

/// The button (of any kind) whose label contains [text].
Finder buttonWith(String text) => find.ancestor(
  of: find.text(text),
  matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
);

bool enabled(WidgetTester tester, String text) =>
    tester.widget<ButtonStyleButton>(buttonWith(text).first).onPressed != null;

/// A whole match played by bots, ending in [Phase.matchEnd].
MatchState finishedMatch() {
  var s = Engine.newMatch(matchSeed: 29, firstDealer: Seats.west);
  for (var i = 0; i < 20000 && s.phase != Phase.matchEnd; i++) {
    s = step(s);
  }
  expect(s.phase, Phase.matchEnd);
  return s;
}

/// Everyone passed: the hand result is waiting to be acknowledged.
MatchState allPassed() {
  var s = Engine.newMatch(matchSeed: 4, firstDealer: Seats.west);
  for (final seat in [Seats.south, Seats.east, Seats.north, Seats.west]) {
    s = apply(s, seat, const PassMove());
  }
  return s;
}

Widget homeWith(SavedMatch? initial) => ProviderScope(
  overrides: testOverrides(MemoryLocalStore(), initial: initial),
  child: MaterialApp(theme: Royal.theme(), home: const TwentyNineHubScreen()),
);

void main() {
  testWidgets('a failed bot move shows the error banner; Retry resumes', (
    tester,
  ) async {
    var failing = true;
    Future<GameAction> flaky(MatchState s, Bot bot) async {
      if (failing) {
        throw StateError('bot crashed');
      }
      return fastThinker(s, bot);
    }

    final s = find2(
      (seed) => playUntil(
        southBids(seed, TrumpChoice.hearts),
        (s) => s.turn != Seats.south,
      ),
    );
    await openTable(tester, s, thinker: flaky);
    await tester.pump(const Duration(milliseconds: 50));
    final c = containerOf(tester);
    final error = c.read(gameProvider).error;
    expect(error, isNotNull);
    expect(find.text(error!), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    failing = false;
    await tester.tap(find.text('Retry'));
    await letBotsPlay(tester);
    expect(c.read(gameProvider).error, isNull);
    expect(find.text('Retry'), findsNothing);
    expect(c.read(gameProvider).match!.state.turn, Seats.south);
  });

  testWidgets('Continue is disabled while the hand result is saving', (
    tester,
  ) async {
    setScreen(tester, portrait);
    final store = HeldStore();
    await tester.pumpWidget(appWith(store, initial: saved(allPassed())));
    await tester.pump();
    expect(enabled(tester, 'Continue'), isTrue);
    store.hold = true;
    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(containerOf(tester).read(gameProvider).busy, isTrue);
    expect(enabled(tester, 'Continue'), isFalse);
    store.release();
    await letBotsPlay(tester);
    expect(find.text('Continue'), findsNothing);
  });

  testWidgets('Play again is disabled while the new match is saving', (
    tester,
  ) async {
    setScreen(tester, portrait);
    final end = finishedMatch();
    final store = HeldStore();
    // The final hand result first, then the match result.
    await tester.pumpWidget(
      appWith(
        store,
        initial: saved(
          end,
          acknowledgedHand: end.lastHandResult!.handNumber - 1,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Continue'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('the match'), findsOneWidget);
    expect(enabled(tester, 'Play again'), isTrue);
    store.hold = true;
    await tester.tap(find.text('Play again'));
    await tester.pump();
    expect(enabled(tester, 'Play again'), isFalse);
    store.release();
    await letBotsPlay(tester);
    expect(find.text('Play again'), findsNothing);
  });

  testWidgets('Home offers Continue for a finished match with an unseen '
      'result, and says what a new match skips', (tester) async {
    setScreen(tester, portrait);
    final end = finishedMatch();
    final unseen = saved(
      end,
      acknowledgedHand: end.lastHandResult!.handNumber - 1,
    );
    expect(unseen.awaitingHandAck, isTrue);
    await tester.pumpWidget(homeWith(unseen));
    await tester.pump();
    expect(find.text('Continue match'), findsOneWidget);
    await tester.tap(find.text('New match vs bots'));
    await tester.pumpAndSettle();
    expect(find.textContaining('final result has not been shown'), findsOne);
    expect(find.textContaining('in progress'), findsNothing);
  });

  testWidgets('Home warns that a match in progress will be lost', (
    tester,
  ) async {
    setScreen(tester, portrait);
    await tester.pumpWidget(homeWith(saved(southAuction())));
    await tester.pump();
    expect(find.text('Continue match'), findsOneWidget);
    await tester.tap(find.text('New match vs bots'));
    await tester.pumpAndSettle();
    expect(find.text('Your match in progress will be lost.'), findsOneWidget);
  });

  testWidgets('Home shows nothing to continue after a seen final result', (
    tester,
  ) async {
    setScreen(tester, portrait);
    final end = finishedMatch();
    await tester.pumpWidget(
      homeWith(saved(end, acknowledgedHand: end.lastHandResult!.handNumber)),
    );
    await tester.pump();
    expect(find.text('Continue match'), findsNothing);
  });

  for (final size in const [Size(360, 640), Size(740, 336), Size(412, 915)]) {
    testWidgets('Reveal trump is a full-size 48 dp button at $size', (
      tester,
    ) async {
      await openTable(tester, southCanCall(), size: size);
      final button = find.byKey(const ValueKey('reveal-button'));
      expect(button, findsOneWidget);
      final shown = tester.getRect(button);
      final own = tester.renderObject<RenderBox>(button).size;
      expect(shown.height, greaterThanOrEqualTo(48));
      expect(shown.height, closeTo(own.height, 0.01), reason: 'not scaled');
      expect(find.text('Reveal trump').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in const [Size(360, 640), Size(360, 740)]) {
    testWidgets('side plates keep clear of the won piles at $size', (
      tester,
    ) async {
      for (final state in [
        southPrivateWithEastCard(),
        botRevealedThenSouth(TrumpChoice.hearts),
      ]) {
        await openTable(tester, state, size: size);
        final piles = find.byType(WonPile);
        expect(piles, findsNWidgets(2));
        for (final seat in [Seats.west, Seats.east, Seats.north]) {
          final plate = tester.getRect(find.byKey(ValueKey('plate-$seat')));
          for (final e in piles.evaluate()) {
            final pile = tester.getRect(find.byWidget(e.widget));
            expect(plate.overlaps(pile), isFalse, reason: 'plate $seat');
          }
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  testWidgets('bid bubbles sit on the seat that bid', (tester) async {
    await openTable(tester, southAuction(), size: const Size(360, 640));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('plate-${Seats.west}')),
        matching: find.text('16'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Pass'));
    await tester.pump();
    // The human's own call shows bottom-left of the felt.
    expect(find.text('You'), findsOneWidget);
    expect(find.text('PASS'), findsWidgets);
    await letBotsPlay(tester);
  });

  testWidgets('the header shows both teams\' hand points', (tester) async {
    final s = botRevealedThenSouth(TrumpChoice.hearts);
    await openTable(tester, s, size: const Size(360, 640));
    final my = Seats.team(Seats.south);
    expect(
      find.bySemanticsLabel('US hand points ${s.cardPoints[my]}'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel('THEM hand points ${s.cardPoints[1 - my]}'),
      findsOneWidget,
    );
  });

  testWidgets('Skip is shown but disabled until the hand is decided', (
    tester,
  ) async {
    await openTable(tester, southPrivateWithEastCard());
    expect(find.text('Skip'), findsOneWidget);
    expect(enabled(tester, 'Skip'), isFalse);
    expect(enabled(tester, 'Last trick'), isFalse); // no trick yet
  });

  for (final (size, min, max) in const [
    (Size(360, 740), 64.0, 64.0),
    (Size(412, 915), 72.0, 72.0),
  ]) {
    testWidgets('hand cards are $min-$max wide at $size', (tester) async {
      await openTable(tester, southPrivateWithEastCard(), size: size);
      final cards = tester.widgetList<PlayingCard>(
        find.descendant(
          of: find.byType(HandView),
          matching: find.byType(PlayingCard),
        ),
      );
      expect(cards, hasLength(8));
      for (final c in cards) {
        expect(c.width, inInclusiveRange(min, max));
      }
    });
  }

  testWidgets('the picked trump survives a rotation', (tester) async {
    await openTable(tester, southPicking(), size: const Size(390, 844));
    await tester.tap(find.text('Hearts'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.textContaining('Hearts trump'), findsOneWidget);
    setScreen(tester, const Size(844, 390));
    await tester.pump();
    expect(find.textContaining('Hearts trump').hitTestable(), findsOneWidget);
    setScreen(tester, const Size(390, 844));
    await tester.pump();
    expect(find.textContaining('Hearts trump').hitTestable(), findsOneWidget);
  });

  for (final size in const [Size(740, 336), Size(915, 412), Size(740, 360)]) {
    testWidgets('every bid control shows without scrolling at $size', (
      tester,
    ) async {
      // South holds and may Hold 17 (the longest label) or Pass.
      var s = Engine.newMatch(matchSeed: 4, firstDealer: Seats.west);
      s = apply(s, Seats.south, const BidMove(16));
      s = apply(s, Seats.east, const BidMove(17));
      await openTable(tester, s, size: size);
      for (final f in [
        find.text('Hold 17'),
        find.text('Pass'),
        find.byTooltip('Higher'),
        find.byTooltip('Lower'),
        find.text('YOUR TURN'),
      ]) {
        expect(f.hitTestable(), findsOneWidget, reason: '$f');
      }
      final rail = tester.getRect(find.byType(Scaffold).first);
      for (final label in ['Hold 17', 'Pass']) {
        final r = tester.getRect(buttonWith(label));
        expect(rail.contains(r.bottomRight - const Offset(1, 1)), isTrue);
        expect(r.height, greaterThanOrEqualTo(44));
      }
      final scrolls = tester.stateList<ScrollableState>(
        find.byType(Scrollable),
      );
      for (final sc in scrolls) {
        expect(sc.position.pixels, 0);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('landscape asks about doubling in the side rail at $size', (
      tester,
    ) async {
      await openTable(
        tester,
        eastBidsUntilSouthDoubles(4, TrumpChoice.spades),
        size: size,
      );
      final slotRect = tester.getRect(find.byKey(const ValueKey('trump-slot')));
      for (final label in ['No double', 'Double (×2)']) {
        final b = buttonWith(label);
        expect(b.hitTestable(), findsOneWidget, reason: label);
        expect(tester.getRect(b).overlaps(slotRect), isFalse, reason: label);
        expect(tester.getSize(b).height, greaterThanOrEqualTo(48));
      }
      await tester.tap(find.text('No double'));
      await tester.pump();
      final m = containerOf(tester).read(gameProvider).match!;
      expect(m.log.first.move, const NoDoubleMove());
      await letBotsPlay(tester);
    });

    testWidgets('the Last trick dialog fits its cards at $size', (
      tester,
    ) async {
      final s = find2(
        (seed) => playUntil(
          southBids(seed, TrumpChoice.clubs),
          (s) => s.turn == Seats.south && s.completedTricks.length >= 2,
        ),
      );
      await openTable(tester, s, size: size);
      await tester.tap(find.text('Last trick'));
      await tester.pumpAndSettle();
      final dialog = tester.getRect(
        find.byKey(const ValueKey('last-trick-dialog')),
      );
      final screen = Offset.zero & size;
      expect(screen.contains(dialog.topLeft), isTrue);
      expect(screen.contains(dialog.bottomRight - const Offset(1, 1)), isTrue);
      for (final p in s.completedTricks.last.cards) {
        final card = tester.getRect(
          find.byKey(ValueKey('last-${p.card.code}')),
        );
        expect(dialog.contains(card.topLeft), isTrue, reason: p.card.code);
        expect(
          dialog.contains(card.bottomRight - const Offset(1, 1)),
          isTrue,
          reason: p.card.code,
        );
        expect(
          find.byKey(ValueKey('last-${p.card.code}')).hitTestable(),
          findsOneWidget,
        );
      }
      expect(find.textContaining(' won · ').hitTestable(), findsOneWidget);
      expect(find.text('Close').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Home fits without scrolling in landscape', (tester) async {
    setScreen(tester, const Size(740, 336));
    await tester.pumpWidget(homeWith(saved(southAuction())));
    await tester.pump();
    for (final label in [
      'Continue match',
      'New match vs bots',
      'Rules',
      'Stats',
      'Settings',
    ]) {
      expect(find.text(label).hitTestable(), findsOneWidget, reason: label);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('a non-bidder never sees "only you" when someone else '
      'reveals (N1)', (tester) async {
    // East bid; North or West (a bot) calls for the reveal.
    final s = find2(
      (seed) => playUntil(
        eastBidsPlay(seed, TrumpChoice.joker),
        (s) =>
            s.turn != Seats.south &&
            s.turn != Seats.east &&
            canCall(s, s.turn!),
      ),
    );
    await openTable(tester, s, thinker: revealingThinker);
    expect(find.text('Trump: hidden'), findsOneWidget);
    var sawPublic = false;
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      expect(find.text('only you'), findsNothing, reason: 'frame $i');
      expect(find.text('Only you know'), findsNothing, reason: 'frame $i');
      final m = containerOf(tester).read(gameProvider).match!;
      if (m.state.trumpRevealed &&
          find.text('everyone').evaluate().isNotEmpty) {
        sawPublic = true;
      }
    }
    expect(sawPublic, isTrue);
    await letBotsPlay(tester);
  });

  for (final size in const [Size(360, 640), Size(360, 580)]) {
    testWidgets('a short portrait screen asks about doubling below the felt '
        'at $size', (tester) async {
      await openTable(
        tester,
        eastBidsUntilSouthDoubles(4, TrumpChoice.spades),
        size: size,
      );
      expect(find.text('Double the contract?'), findsNothing);
      final slotRect = tester.getRect(find.byKey(const ValueKey('trump-slot')));
      final plates = [
        for (final seat in [Seats.west, Seats.north, Seats.east])
          tester.getRect(find.byKey(ValueKey('plate-$seat'))),
      ];
      for (final label in ['No double', 'Double (×2)']) {
        final b = buttonWith(label);
        expect(b.hitTestable(), findsOneWidget, reason: label);
        final r = tester.getRect(b);
        expect(r.top, greaterThan(slotRect.bottom), reason: 'below the felt');
        for (final p in plates) {
          expect(r.overlaps(p), isFalse);
        }
        expect(r.height, greaterThanOrEqualTo(48));
      }
      expect(find.text('East bid 16. Double it?'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('No double'));
      await tester.pump();
      final m = containerOf(tester).read(gameProvider).match!;
      expect(m.log.first.move, const NoDoubleMove());
      await letBotsPlay(tester);
    });
  }

  group('table text', () {
    SeatView viewWith(MatchState s, List<int> scores) => Engine.viewFor(
      MatchState.fromJson({...s.toJson(), 'scores': scores}),
      Seats.south,
    );

    test('matchPointText', () {
      final auction = southAuction(); // nobody has bid yet: stake 1
      expect(matchPointText(viewWith(auction, [0, 0]), Seats.south), isNull);
      expect(
        matchPointText(viewWith(auction, [5, 0]), Seats.south),
        'Match point · your team',
      );
      expect(
        matchPointText(viewWith(auction, [0, -5]), Seats.south),
        'Match point · opponents',
      );
      expect(
        matchPointText(viewWith(auction, [-5, 5]), Seats.south),
        'Match point · both teams',
      );
      // Once South's team holds the contract, only it can end the match.
      final play = southBids(4, TrumpChoice.hearts);
      expect(matchPointText(viewWith(play, [0, 5]), Seats.south), isNull);
      expect(
        matchPointText(viewWith(play, [5, 5]), Seats.south),
        'Match point · your team',
      );
    });

    test('trickWonText uses one wording', () {
      expect(trickWonText(Seats.east, 3, Seats.south), 'East won · 3 pts');
      expect(trickWonText(Seats.south, 1, Seats.south), 'You won · 1 pt');
      expect(trickWonText(Seats.north, 0, Seats.south), 'Partner won · 0 pts');
    });

    test('newMatchWarning names what is lost', () {
      final end = finishedMatch();
      expect(
        newMatchWarning(GameSession(match: saved(southAuction()))),
        'Your match in progress will be lost.',
      );
      expect(
        newMatchWarning(
          GameSession(
            match: saved(
              end,
              acknowledgedHand: end.lastHandResult!.handNumber - 1,
            ),
          ),
        ),
        contains('final result has not been shown'),
      );
    });
  });
}
