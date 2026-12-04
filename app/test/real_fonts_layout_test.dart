// Table layout checks that depend on real text widths (Roboto from the
// Flutter SDK): TRUMP slot text never scaled down, one-line privacy
// captions, trick card size on short phones, and even picker labels.
import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/ui/playing_card.dart';
import 'package:twentynine/src/ui/trick_area.dart';
import 'package:twentynine/src/ui/trump_slot.dart';

import 'real_fonts.dart';
import 'test_helpers.dart';
import 'ui_states.dart';

/// How much [f] is scaled on screen (1 = drawn at its own size).
double scaleOf(WidgetTester tester, Finder f) =>
    tester.getRect(f).height / tester.renderObject<RenderBox>(f).size.height;

final slot = find.byKey(const ValueKey('trump-slot'));
final slotCard = find.byKey(const ValueKey('trump-card'));

/// The caption texts of the TRUMP slot (not the text drawn on its card).
Iterable<Text> captionTexts(WidgetTester tester) => tester
    .widgetList<Text>(find.descendant(of: slot, matching: find.byType(Text)))
    .where(
      (t) => find
          .descendant(of: slotCard, matching: find.byWidget(t))
          .evaluate()
          .isEmpty,
    );

void main() {
  setUpAll(() async {
    expect(await loadRealFonts(), isTrue, reason: 'SDK Roboto fonts');
  });

  final slotStates = <String, MatchState Function()>{
    'can call': southCanCall,
    'public hearts': () => botRevealedThenSouth(TrumpChoice.hearts),
    'public joker': () => botRevealedThenSouth(TrumpChoice.joker),
    'public 7th': () => botRevealedThenSouth(TrumpChoice.seventhCard),
    'private 7th': southSeventhPrivate,
    'forced 7th': southForcedSeventh,
    'private hearts': southPrivateWithEastCard,
    'hidden, doubling': () => eastBidsUntilSouthDoubles(4, TrumpChoice.spades),
  };

  // 360x580 and 700x284: what a 360x640 / 740x336 phone leaves the app.
  for (final size in const [
    Size(360, 640),
    Size(740, 336),
    Size(360, 580),
    Size(700, 284),
  ]) {
    testWidgets('TRUMP slot text is never scaled down at $size (N9)', (
      tester,
    ) async {
      for (final e in slotStates.entries) {
        await openTable(tester, e.value(), size: size);
        final title = find.descendant(of: slot, matching: find.text('TRUMP'));
        final scale = scaleOf(tester, title);
        expect(scale, closeTo(1, 0.001), reason: '${e.key}: slot scale');
        expect(
          tester.widget<Text>(title).style!.fontSize! * scale,
          greaterThanOrEqualTo(12.99),
          reason: e.key,
        );
        for (final t in captionTexts(tester)) {
          final shown = t.style!.fontSize! * scaleOf(tester, find.byWidget(t));
          expect(
            shown,
            greaterThanOrEqualTo(11.99),
            reason: '${e.key}: "${t.data}"',
          );
        }
        expect(tester.takeException(), isNull, reason: e.key);
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  for (final size in const [
    Size(412, 915),
    Size(360, 740),
    Size(360, 640),
    Size(740, 336),
    Size(740, 360),
  ]) {
    testWidgets('privacy captions fit on one line at $size (U22)', (
      tester,
    ) async {
      final cases = {
        'private': (southPrivateWithEastCard(), onlyYouKnowText),
        'public': (botRevealedThenSouth(TrumpChoice.hearts), revealedToAllText),
      };
      for (final MapEntry(key: key, value: (state, text)) in cases.entries) {
        await openTable(tester, state, size: size);
        final caption = find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.text(text),
        );
        expect(caption, findsOneWidget, reason: key);
        final style = tester.widget<Text>(caption).style!;
        expect(
          tester.getSize(caption).height,
          lessThan(style.fontSize! * style.height! * 1.5),
          reason: '"$text" wraps',
        );
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  testWidgets('trick cards stay at least 40 wide on 360x640 (U12)', (
    tester,
  ) async {
    for (final state in [
      southPrivateWithEastCard(),
      botRevealedThenSouth(TrumpChoice.hearts),
      southForcedSeventh(),
    ]) {
      await openTable(tester, state, size: const Size(360, 640));
      await tester.pump(const Duration(milliseconds: 300)); // deal-in done
      final cards = tester.widgetList<PlayingCard>(
        find.descendant(
          of: find.byType(TrickArea),
          matching: find.byType(PlayingCard),
        ),
      );
      expect(cards, isNotEmpty);
      for (final c in cards) {
        expect(
          c.width,
          greaterThanOrEqualTo(40),
          reason: '${state.trumpChoice} ${state.trumpRevealed}',
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    }
  });

  for (final size in const [Size(360, 640), Size(740, 336), Size(412, 915)]) {
    testWidgets('picker labels share one size at $size (U8)', (tester) async {
      await openTable(tester, southPicking(), size: size);
      final heights = {
        for (final s in ['Spades', 'Hearts', 'Diamonds', 'Clubs'])
          s: tester.getSize(find.text(s)).height,
      };
      final first = heights.values.first;
      for (final e in heights.entries) {
        expect(e.value, closeTo(first, 0.01), reason: e.key);
      }
      final label = find.text('Diamonds');
      final shown =
          tester.widget<Text>(label).style!.fontSize! * scaleOf(tester, label);
      expect(shown, greaterThanOrEqualTo(12), reason: 'Diamonds');
      expect(
        tester.getSize(find.text('7th\nCARD')).height,
        greaterThan(first),
        reason: 'titles stay bigger than suit names',
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in const [Size(740, 336), Size(740, 360), Size(700, 284)]) {
    testWidgets('the side rail fits its status and controls at $size', (
      tester,
    ) async {
      var hold = Engine.newMatch(matchSeed: 4, firstDealer: Seats.west);
      hold = apply(hold, Seats.south, const BidMove(16));
      hold = apply(hold, Seats.east, const BidMove(17));
      final states = {
        'reveal': southCanCall(),
        'hold': hold,
        'double': eastBidsUntilSouthDoubles(4, TrumpChoice.spades),
        'forced 7th': southForcedSeventh(),
      };
      for (final e in states.entries) {
        await openTable(tester, e.value, size: size);
        await tester.pump(const Duration(milliseconds: 300));
        for (final s in tester.stateList<ScrollableState>(
          find.byType(Scrollable),
        )) {
          expect(
            s.position.maxScrollExtent,
            0,
            reason: '${e.key}: nothing squeezed or scrolled away',
          );
        }
        expect(find.text('YOUR TURN').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull, reason: e.key);
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  testWidgets('the bidding box keeps clear of Partner at 700x284 (N3)', (
    tester,
  ) async {
    var s = Engine.newMatch(matchSeed: 4, firstDealer: Seats.west);
    s = apply(s, Seats.south, const BidMove(16));
    s = apply(s, Seats.east, const BidMove(17));
    await openTable(tester, s, size: const Size(700, 284));
    final box = tester.getRect(find.text('BIDDING'));
    final partner = tester.getRect(
      find.byKey(const ValueKey('plate-${Seats.north}')),
    );
    expect(box.overlaps(partner), isFalse);
  });

  for (final size in const [Size(360, 580), Size(360, 640)]) {
    testWidgets('trick cards clear the TRUMP slot as drawn at $size', (
      tester,
    ) async {
      for (final state in [
        southPrivateWithEastCard(),
        botRevealedThenSouth(TrumpChoice.hearts),
        southForcedSeventh(),
      ]) {
        await openTable(tester, state, size: size);
        await tester.pump(const Duration(milliseconds: 300));
        final slotRect = tester.getRect(slot);
        for (final e
            in find
                .descendant(
                  of: find.byType(TrickArea),
                  matching: find.byType(PlayingCard),
                )
                .evaluate()) {
          final card = tester.getRect(find.byWidget(e.widget));
          expect(card.overlaps(slotRect), isFalse, reason: '$card');
          expect(card.width, greaterThanOrEqualTo(40));
        }
        await tester.pumpWidget(const SizedBox());
      }
    });
  }
}
