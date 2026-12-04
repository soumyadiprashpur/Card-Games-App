import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/game/game_controller.dart';
import 'package:twentynine/src/game/providers.dart';
import 'package:twentynine/src/ui/playing_card.dart';
import 'package:twentynine/src/ui/hand_view.dart';
import 'package:twentynine/src/ui/trick_area.dart';
import 'package:twentynine/src/ui/table_text.dart';
import 'package:twentynine/src/ui/table_screen.dart';
import 'package:twentynine/src/persistence/local_store.dart';

import 'test_helpers.dart';

import 'ui_states.dart';

/// Lets the trick cards finish scaling in (they start at 60 % size), so
/// rects are measured as finally drawn.
Future<void> settleCards(WidgetTester tester) =>
    tester.pump(const Duration(milliseconds: 300));

final trumpBack = find.byWidgetPredicate(
  (w) => w is CardBack && w.label == 'Trump card, face down',
);

void main() {
  testWidgets('bidder sees their own trump with "Only you know"', (
    tester,
  ) async {
    final s = find2(
      (seed) => playUntil(
        southBids(seed, TrumpChoice.hearts),
        (s) => s.turn == Seats.south,
      ),
    );
    await openTable(tester, s);
    expect(find.text('TRUMP'), findsOneWidget);
    expect(find.text('Only you know'), findsOneWidget);
    expect(find.text('only you'), findsOneWidget); // top-bar chip
    expect(find.text('Hearts'), findsWidgets);
    expect(find.text('Revealed to all'), findsNothing);
    expect(find.byType(CardBack), findsWidgets); // won-trick piles only
    expect(trumpBack, findsNothing);
  });

  testWidgets('after a reveal the slot says "Revealed to all"', (tester) async {
    final s = botRevealedThenSouth(TrumpChoice.hearts);
    await openTable(tester, s);
    final who = seatName(s.revealedBy!, Seats.south);
    expect(find.text('Revealed to all'), findsOneWidget);
    expect(
      find.text('by $who ·\u00A0trick\u00A0${s.revealTrick}'),
      findsOneWidget,
      reason: 'names who revealed and when',
    );
    expect(find.text('everyone'), findsOneWidget); // top-bar chip
    expect(find.text('Only you know'), findsNothing);
  });

  testWidgets('a non-bidder sees a face-down TRUMP card', (tester) async {
    final s = eastBidsUntilSouthDoubles(4, TrumpChoice.spades);
    expect(s.turn, Seats.south);
    await openTable(tester, s);
    expect(find.text('TRUMP'), findsOneWidget);
    expect(find.text('Only East knows'), findsOneWidget);
    expect(find.text('Trump: hidden'), findsOneWidget);
    expect(trumpBack, findsOneWidget);
    expect(find.text('Only you know'), findsNothing);
    expect(find.text('Spades'), findsNothing);
    // Doubling is a card on the felt; "No double" is the default.
    expect(find.text('Double the contract?'), findsOneWidget);
    await tester.tap(find.text('No double'));
    await tester.pump();
    final m = containerOf(tester).read(gameProvider).match!;
    expect(m.log.first.move, const NoDoubleMove());
    await letBotsPlay(tester); // let the bots finish their turns
  });

  testWidgets('Reveal trump button + confirm sends CallRevealMove', (
    tester,
  ) async {
    final s = southCanCall();
    await openTable(tester, s);
    expect(find.textContaining('reveal trump'), findsOneWidget); // prompt
    await tester.tap(find.text('Reveal trump'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Reveal trump?'), findsOneWidget);
    expect(find.textContaining('Everyone will see it'), findsOneWidget);
    await tester.tap(find.text('Reveal'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final m = containerOf(tester).read(gameProvider).match!;
    expect(m.log.last.move, const CallRevealMove());
    expect(m.log.last.seat, Seats.south);
    expect(find.text('Revealed to all'), findsOneWidget);
    expect(find.textContaining('You revealed trump'), findsOneWidget);
    expect(
      find.textContaining(
        RegExp(
          'you must play a Hearts card|No Hearts \\(trump\\) left: play any card',
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('tapping the TRUMP slot opens the reveal confirmation', (
    tester,
  ) async {
    final s = southCanCall();
    await openTable(tester, s);
    await tester.tap(find.text('Tap to reveal'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final c = containerOf(tester);
    expect(c.read(gameProvider).match!.log, isEmpty);
    await tester.tap(find.text('Tap to reveal'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Reveal'));
    await tester.pump();
    expect(c.read(gameProvider).match!.log.single.move, const CallRevealMove());
  });

  testWidgets('a bot reveal shows a banner naming the revealer', (
    tester,
  ) async {
    final s = find2(
      (seed) => playUntil(
        southBids(seed, TrumpChoice.hearts),
        (s) => s.turn != Seats.south && canCall(s, s.turn!),
      ),
    );
    final who = seatName(s.turn!, Seats.south);
    await openTable(tester, s, thinker: revealingThinker);
    var seen = false;
    for (var i = 0; i < 20 && !seen; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      seen = find
          .textContaining('$who revealed trump: ￼ Hearts') // chip
          .evaluate()
          .isNotEmpty;
    }
    expect(seen, isTrue, reason: 'banner names $who');
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('Revealed to all'), findsOneWidget);
    // The banner goes away after about 2.5 s.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('revealed trump:'), findsNothing);
  });

  testWidgets('a Joker reveal shows "No trump"', (tester) async {
    final s = botRevealedThenSouth(TrumpChoice.joker);
    expect(s.trumpRevealed, isTrue);
    await openTable(tester, s);
    expect(find.text('NO\nTRUMP'), findsOneWidget);
    expect(find.text('No trump (Joker)'), findsOneWidget);
    expect(find.text('Revealed to all'), findsOneWidget);
    expect(find.text('No trump'), findsOneWidget); // chip
  });

  testWidgets('forced 7th card: the slot plays it', (tester) async {
    final s = find2(
      (seed) => playUntil(southBids(seed, TrumpChoice.seventhCard), (s) {
        if (s.turn != Seats.south) return false;
        final legal = Engine.legalActions(s, Seats.south);
        return s.trickNumber < 8 &&
            legal.length == 1 &&
            legal.single == PlayCardMove(s.faceDown!) &&
            !s.trumpRevealed;
      }),
    );
    await openTable(tester, s);
    expect(
      find.text('Reveal and play your 7th card (${cardSpoken(s.faceDown!)})'),
      findsOneWidget,
    );
    await tester.tap(find.text('Play 7th card'));
    await tester.pump();
    final m = containerOf(tester).read(gameProvider).match!;
    expect(m.log.single.move, PlayCardMove(s.faceDown!));
    expect(m.state.revealForced, isTrue);
  });

  testWidgets('Last trick dialog shows the cards and the winner', (
    tester,
  ) async {
    final s = find2(
      (seed) => playUntil(
        southBids(seed, TrumpChoice.clubs),
        (s) => s.turn == Seats.south && s.completedTricks.length >= 2,
      ),
    );
    await openTable(tester, s);
    await tester.tap(find.text('Last trick'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final t = s.completedTricks.last;
    expect(
      find.text('Last trick (trick ${s.completedTricks.length})'),
      findsOneWidget,
    );
    expect(
      find.text(
        '${seatName(t.winner, Seats.south)} won · '
        '${t.points} ${t.points == 1 ? 'pt' : 'pts'}',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining(' won · '), findsNothing);
  });

  testWidgets('forced reveal in trick 8 is visible before the hand result', (
    tester,
  ) async {
    final state = find2(
      (seed) => playUntil(
        southBids(seed, TrumpChoice.seventhCard),
        (s) =>
            s.trickNumber == 8 &&
            s.currentTrick.length == 3 &&
            s.turn == Seats.south &&
            s.faceDown != null,
      ),
    );
    setScreen(tester, const Size(360, 640));
    const collection = trickCollectionDuration;
    await tester.pumpWidget(
      appWith(
        MemoryLocalStore(),
        initial: saved(state),
        trickPause: collection,
      ),
    );
    await tester.pump();
    await tester.tap(find.text('Play 7th card'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('reveal-banner')), findsOneWidget);
    expect(find.text('Revealed to all'), findsOneWidget);
    expect(find.text('Continue'), findsNothing);
    await tester.pump(collection);
    expect(find.text('Continue'), findsNothing);
    await tester.pump(lastTrickRevealHold);
    expect(find.text('Continue'), findsOneWidget);
    expect(
      find.textContaining('7th card played by you in trick 8'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  for (final size in const [
    Size(360, 740),
    Size(412, 915),
    Size(740, 360),
    Size(915, 412),
    Size(360, 640),
    Size(740, 336),
  ]) {
    testWidgets('trump slot states lay out at $size', (tester) async {
      final states = [
        southCanCall(),
        botRevealedThenSouth(TrumpChoice.hearts),
        botRevealedThenSouth(TrumpChoice.joker),
        botRevealedThenSouth(TrumpChoice.seventhCard),
        find2(
          (seed) => playUntil(
            southBids(seed, TrumpChoice.seventhCard),
            (s) => s.turn == Seats.south && s.faceDown != null,
          ),
        ),
        eastBidsUntilSouthDoubles(4, TrumpChoice.spades),
      ];
      for (final s in states) {
        await openTable(tester, s, size: size);
        expect(find.textContaining('TRUMP'), findsWidgets);
        expect(tester.takeException(), isNull, reason: '$size ${s.phase}');
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  // The last two are what a 360x640 / 740x336 phone leaves the app after
  // its status and navigation bars.
  for (final size in const [
    Size(360, 640),
    Size(360, 740),
    Size(740, 336),
    Size(740, 360),
    Size(360, 580),
    Size(700, 284),
  ]) {
    testWidgets('trick, seats and trump keep clear at $size', (tester) async {
      await openTable(tester, southPrivateWithEastCard(), size: size);
      await settleCards(tester); // measure the cards as drawn
      final slotCard = tester.getRect(find.byKey(const ValueKey('trump-card')));
      final slotTitle = tester.getRect(find.text('TRUMP'));
      final privacy = tester.getRect(find.byKey(const ValueKey('trump-what')));
      final east = tester.getRect(find.byKey(const ValueKey('plate-1')));
      final onFelt = find.descendant(
        of: find.byType(TrickArea),
        matching: find.byType(PlayingCard),
      );
      expect(onFelt, findsWidgets);
      for (final element in onFelt.evaluate()) {
        final origin = find.byWidget(element.widget);
        final card = tester.getRect(origin);
        expect(
          card.overlaps(slotCard),
          isFalse,
          reason: 'trick card vs trump card',
        );
        expect(
          card.overlaps(slotTitle),
          isFalse,
          reason: 'trick card vs trump title',
        );
        expect(
          card.overlaps(privacy),
          isFalse,
          reason: 'trick card vs trump caption',
        );
      }
      expect(east.overlaps(slotTitle), isFalse, reason: 'East vs trump title');
      expect(east.overlaps(slotCard), isFalse, reason: 'East vs trump card');
      // (The test font's wide glyphs make the captions huge on the two
      // smallest sizes; real_fonts_layout_test checks those at true size.)
      if (size != const Size(360, 580) && size != const Size(700, 284)) {
        // (The test font's wide glyphs make captions huge on the two smallest
        // sizes; real_fonts_layout_test checks those at true size.)
        if (size != const Size(360, 580) && size != const Size(700, 284)) {
          expect(slotCard.width, greaterThanOrEqualTo(44));
        }
      }
      expect(
        find.descendant(
          of: find.byType(HandView),
          matching: find.byType(PlayingCard),
        ),
        findsNWidgets(8),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('East’s bid badge and the forced seventh clear trump at $size', (
      tester,
    ) async {
      final eastBid = find2(
        (seed) => playUntil(
          eastBidsPlay(seed, TrumpChoice.spades),
          (s) =>
              s.turn == Seats.south &&
              s.currentTrick.any((p) => p.seat == Seats.east),
        ),
      );
      for (final state in [eastBid, southForcedSeventh()]) {
        await openTable(tester, state, size: size);
        await settleCards(tester);
        final slotTitle = tester.getRect(find.text('TRUMP'));
        final slotCard = tester.getRect(
          find.byKey(const ValueKey('trump-card')),
        );
        final east = tester.getRect(find.byKey(const ValueKey('plate-1')));
        final onFelt = find.descendant(
          of: find.byType(TrickArea),
          matching: find.byType(PlayingCard),
        );
        final detail =
            '${state.bidder} bidder, East $east, title $slotTitle, card $slotCard';
        expect(east.overlaps(slotTitle), isFalse, reason: detail);
        expect(east.overlaps(slotCard), isFalse, reason: detail);
        for (final element in onFelt.evaluate()) {
          final card = tester.getRect(find.byWidget(element.widget));
          expect(
            card.overlaps(slotTitle),
            isFalse,
            reason: '$detail, trick $card',
          );
          expect(
            card.overlaps(slotCard),
            isFalse,
            reason: '$detail, trick $card',
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('picker options and confirm are accessible at $size', (
      tester,
    ) async {
      await openTable(tester, southPicking(), size: size);
      for (final label in [
        'Spades',
        'Hearts',
        'Diamonds',
        'Clubs',
        'JOKER',
        '7th\nCARD',
      ]) {
        expect(find.text(label).hitTestable(), findsOneWidget, reason: label);
      }
      await tester.tap(find.text('Hearts'));
      await tester.pump(const Duration(milliseconds: 200));
      final confirm = find.textContaining('Hearts trump');
      expect(confirm.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
