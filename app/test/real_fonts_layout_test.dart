// Table layout checks that depend on real text widths (Roboto from the
// Flutter SDK): TRUMP slot text never scaled down, one-line privacy
// captions, trick card size on short phones, and even picker labels.
import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/table/table_source.dart';
import 'package:twentynine/src/ui/hand_view.dart';
import 'package:twentynine/src/ui/table_screen.dart';
import 'package:twentynine/src/ui/theme.dart';
import 'package:twentynine/src/ui/playing_card.dart';
import 'package:twentynine/src/game/game_controller.dart';
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/ui/trick_area.dart';
import 'package:twentynine/src/ui/trump_picker.dart';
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

class _NoCommands implements MatchCommands {
  @override
  Future<String?> play(Move move) async => null;
  @override
  Future<void> acknowledgeHand() async {}
  @override
  Future<void> skip() async {}
  @override
  Future<void> retry() async {}
  @override
  void clearError() {}
  @override
  Future<void> playAgain() async {}
  @override
  void leave(BuildContext context) {}
}

/// The table as an online client draws [s] for South: real names, a room
/// subtitle and (if [deadline]) my turn deadline.
Future<void> _openOnline(
  WidgetTester tester,
  MatchState s, {
  required Size size,
  Duration? deadline = const Duration(seconds: 20),
}) async {
  setScreen(tester, size);
  final legal = s.turn == Seats.south
      ? Engine.legalActions(s, Seats.south)
      : const <Move>[];
  final model = TableModel(
    view: Engine.viewFor(s, Seats.south),
    legal: legal,
    subtitle: 'Room 506 314',
    labels: const SeatLabels(
      Seats.south,
      names: ['Tester', 'Priyanka Chatterjee', 'Asha', 'Ravi'],
    ),
    online: OnlineExtras(
      turnDeadline: deadline == null ? null : DateTime.now().add(deadline),
      turnLimit: const Duration(seconds: 30),
    ),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: testOverrides(MemoryLocalStore()),
      child: MaterialApp(
        theme: Royal.theme(),
        home: ProviderScope(
          overrides: [
            tableModelProvider.overrideWithValue(model),
            matchCommandsProvider.overrideWithValue(_NoCommands()),
          ],
          child: const TableScreen(),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// South on turn in play with [n] cards in hand.
MatchState _southWithCards(int n) => find2(
  (seed) => playUntil(
    eastBidsPlay(seed, TrumpChoice.hearts),
    (s) => s.turn == Seats.south && s.hands[Seats.south].length == n,
  ),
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

  // A hand played out by bots from [s]: the result waits to be acknowledged.
  MatchState handOver(MatchState s) {
    final hand = s.handNumber;
    while (s.handNumber == hand && s.phase != Phase.matchEnd) {
      s = step(s);
    }
    return s;
  }

  MatchState matchOver() {
    var s = Engine.newMatch(matchSeed: 29, firstDealer: Seats.west);
    for (var i = 0; i < 20000 && s.phase != Phase.matchEnd; i++) {
      s = step(s);
    }
    expect(s.phase, Phase.matchEnd);
    return s;
  }

  /// [button] is fully on screen, outside any scroll area, and tappable.
  void expectPinned(WidgetTester tester, Finder button, Size size, String why) {
    expect(button.hitTestable(), findsOneWidget, reason: why);
    final r = tester.getRect(button);
    expect(Offset.zero & size, _Contains(r), reason: '$why: $r');
    expect(
      find.ancestor(of: button, matching: find.byType(Scrollable)),
      findsNothing,
      reason: '$why: never scrolled away',
    );
  }

  for (final size in const [
    Size(700, 284),
    Size(740, 336),
    Size(360, 580),
    Size(390, 844),
  ]) {
    testWidgets('result buttons stay pinned and visible at $size', (
      tester,
    ) async {
      // The longest hand results: the 7th card as trump, and a pair shown.
      final hands = {
        '7th card': handOver(
          find2(
            (seed) => playUntil(
              southBids(seed, TrumpChoice.seventhCard),
              (s) => s.trickNumber == 8,
            ),
          ),
        ),
        'pair': find2((seed) {
          final s = handOver(southBids(seed, TrumpChoice.hearts));
          return s.lastHandResult?.pairClaimedBy != null ? s : null;
        }),
      };
      for (final e in hands.entries) {
        await openTable(tester, e.value, size: size);
        final button = find.ancestor(
          of: find.text('Continue'),
          matching: find.byType(FilledButton),
        );
        expectPinned(tester, button, size, e.key);
        expect(tester.takeException(), isNull, reason: e.key);
        await tester.tap(button);
        await tester.pump();
        await tester.pump();
        expect(
          containerOf(tester).read(gameProvider).match!.awaitingHandAck,
          isFalse,
          reason: '${e.key}: Continue works',
        );
        await tester.pumpWidget(const SizedBox());
      }

      final end = matchOver();
      setScreen(tester, size);
      await tester.pumpWidget(
        appWith(
          MemoryLocalStore(),
          initial: saved(
            end,
            acknowledgedHand: end.lastHandResult!.handNumber - 1,
          ),
        ),
      );
      await tester.pump();
      // The last hand's result first, then the match result.
      expect(
        find.text('Hand ${end.lastHandResult!.handNumber} · final hand'),
        findsOneWidget,
      );
      expect(find.textContaining('the match'), findsNothing);
      await tester.tap(find.text('Continue'));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('the match'), findsOneWidget);
      for (final label in ['Play again', 'Home']) {
        final button = find.ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        );
        expectPinned(tester, button, size, label);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  }

  /// Every text under [of] that is cut short (ellipsis or lost lines).
  List<String> cutTexts(WidgetTester tester, Finder of) => [
    for (final e
        in find.descendant(of: of, matching: find.byType(RichText)).evaluate())
      if ((e.renderObject! as RenderParagraph).didExceedMaxLines)
        (e.widget as RichText).text.toPlainText(),
  ];

  for (final size in const [Size(740, 336), Size(700, 284)]) {
    testWidgets('the forced 7th-card hint is never cut at $size', (
      tester,
    ) async {
      await openTable(tester, southForcedSeventh(), size: size);
      await tester.pump(const Duration(milliseconds: 300));
      final hint = find.textContaining('Play your 7th card');
      expect(hint, findsOneWidget);
      expect(
        tester.renderObject<RenderParagraph>(hint).didExceedMaxLines,
        isFalse,
        reason: tester.widget<Text>(hint).data,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final size in const [Size(360, 580), Size(360, 640)]) {
    testWidgets("the bidder's BID badge is never cut at $size", (tester) async {
      final states = {
        'East bid': find2(
          (seed) => playUntil(
            eastBidsPlay(seed, TrumpChoice.hearts),
            (s) => s.turn == Seats.south,
          ),
        ),
        'public hearts': botRevealedThenSouth(TrumpChoice.hearts),
        'East doubling': eastBidsUntilSouthDoubles(4, TrumpChoice.spades),
      };
      for (final e in states.entries) {
        await openTable(tester, e.value, size: size);
        await tester.pump(const Duration(milliseconds: 300));
        final plate = find.byKey(const ValueKey('plate-${Seats.east}'));
        if (e.key.startsWith('East')) {
          expect(
            find.descendant(of: plate, matching: find.byIcon(Icons.gavel)),
            findsOneWidget,
            reason: e.key,
          );
        }
        for (final seat in const [0, 1, 2, 3]) {
          final p = find.byKey(ValueKey('plate-$seat'));
          if (p.evaluate().isEmpty) continue;
          expect(cutTexts(tester, p), isEmpty, reason: '${e.key}, seat $seat');
        }
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  for (final size in const [Size(412, 915), Size(390, 844), Size(360, 580)]) {
    testWidgets('the portrait picker is centred in its pane at $size', (
      tester,
    ) async {
      await openTable(tester, southPicking(), size: size);
      final picker = find.byType(TrumpPicker);
      final pane = tester.getRect(
        find.ancestor(of: picker, matching: find.byType(Align)).first,
      );
      final r = tester.getRect(picker);
      final above = r.top - pane.top;
      final below = pane.bottom - r.bottom;
      expect(above, greaterThanOrEqualTo(0));
      expect(below, greaterThanOrEqualTo(0));
      expect((above - below).abs(), lessThan(2), reason: '$above vs $below');
      expect(tester.takeException(), isNull);
    });
  }

  // ------------------------------------------------- online (audit e2e)

  for (final size in const [
    Size(360, 580),
    Size(700, 284),
    Size(390, 844),
    Size(740, 336),
  ]) {
    testWidgets('my turn countdown fits beside YOUR TURN at $size', (
      tester,
    ) async {
      var hold = Engine.newMatch(matchSeed: 4, firstDealer: Seats.west);
      hold = apply(hold, Seats.south, const BidMove(16));
      hold = apply(hold, Seats.east, const BidMove(17));
      final states = {
        'bid': southAuction(),
        'hold': hold,
        'reveal': southCanCall(),
        'forced 7th': southForcedSeventh(),
        'double': eastBidsUntilSouthDoubles(4, TrumpChoice.spades),
        'trump': southPicking(),
      };
      final screen = Offset.zero & size;
      for (final e in states.entries) {
        await _openOnline(tester, e.value, size: size);
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: e.key);
        final countdown = find.byKey(const ValueKey('my-turn-countdown'));
        expect(countdown, findsOneWidget, reason: e.key);
        final ring = tester.getRect(countdown);
        expect(screen, _Contains(ring), reason: '${e.key}: on screen');
        expect(ring.width, greaterThanOrEqualTo(18), reason: e.key);
        final label = find.text('YOUR TURN');
        if (label.evaluate().isNotEmpty) {
          expect(label.hitTestable(), findsOneWidget, reason: e.key);
          expect(
            tester.getRect(label).overlaps(ring),
            isFalse,
            reason: '${e.key}: beside the label',
          );
          final p = tester.renderObject<RenderParagraph>(label);
          expect(p.didExceedMaxLines, isFalse, reason: e.key);
        }
        final secs = find.byKey(const ValueKey('my-turn-seconds'));
        expect(ring, _Contains(tester.getRect(secs)), reason: e.key);
        if (size.width > size.height) {
          for (final st in tester.stateList<ScrollableState>(
            find.descendant(
              of: find.byType(TableScreen),
              matching: find.byType(Scrollable),
            ),
          )) {
            if (st.position.axis != Axis.vertical) continue;
            expect(
              st.position.maxScrollExtent,
              0,
              reason: '${e.key}: nothing squeezed or scrolled away',
            );
          }
        }
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  for (final size in const [Size(740, 336), Size(700, 284)]) {
    testWidgets('the landscape header shows the whole room code at $size', (
      tester,
    ) async {
      for (final s in [southCanCall(), southAuction()]) {
        await _openOnline(tester, s, size: size);
        final code = find.textContaining('Room 506 314');
        expect(code, findsOneWidget);
        final p = tester.renderObject<RenderParagraph>(code);
        expect(p.didExceedMaxLines, isFalse);
        expect(tester.getRect(code).right, lessThanOrEqualTo(size.width));
        expect(find.textContaining('Hand '), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });
  }

  for (final size in const [Size(360, 640), Size(390, 844), Size(412, 915)]) {
    testWidgets('5 to 8 cards are one row in portrait at $size', (
      tester,
    ) async {
      final cards = find.descendant(
        of: find.byType(HandView),
        matching: find.byType(PlayingCard),
      );
      // Rows of cards, top to bottom (a playable card is lifted a little).
      List<int> rows() {
        final bottoms = [
          for (final e in cards.evaluate())
            tester.getRect(find.byWidget(e.widget)).bottom,
        ]..sort();
        final out = <int>[];
        double? last;
        for (final b in bottoms) {
          if (last == null || b - last > 20) {
            out.add(1);
          } else {
            out[out.length - 1]++;
          }
          last = b;
        }
        return out;
      }

      await openTable(tester, _southWithCards(5), size: size);
      expect(cards, findsNWidgets(5));
      expect(rows(), [5], reason: 'one row');
      final w = tester.getSize(cards.first).width;
      expect(w, greaterThanOrEqualTo(HandView.minOneRowCard));
      for (final e in cards.evaluate()) {
        expect(
          Offset.zero & size,
          _Contains(tester.getRect(find.byWidget(e.widget))),
        );
      }
      // 6 to 8 cards stay in one row, overlapping a little: each card keeps
      // its rank corner (and points badge) uncovered, and all stay on screen.
      for (final n in [6, 7, 8]) {
        await tester.pumpWidget(const SizedBox());
        await openTable(tester, _southWithCards(n), size: size);
        expect(cards, findsNWidgets(n));
        expect(rows(), [n], reason: '$n cards in one row');
        final rects = [
          for (final e in cards.evaluate())
            tester.getRect(find.byWidget(e.widget)),
        ]..sort((a, b) => a.left.compareTo(b.left));
        for (var i = 0; i < rects.length; i++) {
          expect(Offset.zero & size, _Contains(rects[i]));
          if (i > 0) {
            final shown = rects[i].left - rects[i - 1].left;
            expect(
              shown,
              greaterThanOrEqualTo(
                rects[i - 1].width * HandView.minVisible - 0.5,
              ),
            );
          }
        }
        expect(rects.first.width, greaterThanOrEqualTo(48));
      }
      expect(tester.takeException(), isNull);
    });
  }
}

class _Contains extends Matcher {
  const _Contains(this.inner);
  final Rect inner;

  @override
  bool matches(Object? item, Map<dynamic, dynamic> matchState) {
    final outer = item! as Rect;
    return inner.left >= outer.left - 0.01 &&
        inner.top >= outer.top - 0.01 &&
        inner.right <= outer.right + 0.01 &&
        inner.bottom <= outer.bottom + 0.01;
  }

  @override
  Description describe(Description d) => d.add('contains $inner');
}
