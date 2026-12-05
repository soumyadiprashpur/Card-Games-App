// The poker table at phone sizes with real (Roboto) text widths, for every
// seat count 2..10 with long-ish names: during a hand with bets out, with
// the raise panel open, and with a showdown result up. Every plate, card,
// the pot and the buttons are wholly on screen, nothing overlaps, no text
// is cut, and the seats are spread evenly around the oval: mirrored
// left/right, me at the bottom, the middle seat (even counts) at the top.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Card;
import 'package:poker_engine/poker_engine.dart';
import 'package:twentynine/src/poker/poker_table_model.dart';

import '../real_fonts.dart';
import 'poker_support.dart';

const sizes = [
  Size(360, 580),
  Size(360, 640),
  Size(412, 915),
  Size(700, 284),
  Size(740, 336),
];

const seatCounts = [2, 3, 4, 5, 6, 7, 8, 9, 10];

Finder byKey(String k) => find.byKey(ValueKey(k));

Rect rectOf(WidgetTester tester, String key) => tester.getRect(byKey(key));

void expectOnScreen(WidgetTester tester, Rect r, String why) {
  final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
  expect(r.left, greaterThanOrEqualTo(-0.5), reason: why);
  expect(r.top, greaterThanOrEqualTo(-0.5), reason: why);
  expect(r.right, lessThanOrEqualTo(screen.width + 0.5), reason: why);
  expect(r.bottom, lessThanOrEqualTo(screen.height + 0.5), reason: why);
}

void expectApart(Rect a, Rect b, String why) {
  final i = a.intersect(b);
  expect(
    i.width <= 0.5 || i.height <= 0.5,
    isTrue,
    reason: '$why overlap: $a vs $b',
  );
}

/// How much [f] is scaled on screen (1 = its own size).
double scaleOf(WidgetTester tester, Finder f) =>
    tester.getRect(f).height / tester.renderObject<RenderBox>(f).size.height;

void checkTable(WidgetTester tester, PokerTableModel model, String label) {
  final ex = tester.takeException();
  expect(ex, isNull, reason: label);
  final seats = model.seats;
  final me = model.mySeat;
  final felt = <String, Rect>{};
  for (var s = 0; s < seats; s++) {
    final plate = rectOf(tester, 'poker-plate-$s');
    expectOnScreen(tester, plate, '$label plate $s');
    if (s != me) felt['seat $s'] = rectOf(tester, 'poker-seat-$s');
    // Names stay readable.
    expect(
      scaleOf(tester, byKey('plate-name-$s')),
      greaterThan(0.6),
      reason: '$label name $s',
    );
  }
  felt['board'] = rectOf(tester, 'poker-board');
  felt['pot'] = rectOf(tester, 'poker-pot');
  if (byKey('poker-bet-$me').evaluate().isNotEmpty) {
    felt['my bet'] = rectOf(tester, 'poker-bet-$me');
  }
  final below = <String, Rect>{
    'my plate': rectOf(tester, 'poker-plate-$me'),
    if (model.view!.myHoleCards.isNotEmpty || model.resultHoleCards.isNotEmpty)
      'hole cards': rectOf(tester, 'poker-hole-cards'),
  };
  for (final k in [
    'poker-action-fold',
    'poker-action-check',
    'poker-action-call',
    'poker-action-raise',
    'poker-action-allin',
    'poker-raise-slider',
    'poker-raise-confirm',
    'poker-raise-cancel',
    'poker-preset-halfPot',
    'poker-preset-allIn',
    'poker-result-continue',
  ]) {
    if (byKey(k).evaluate().isEmpty) continue;
    expect(byKey(k).hitTestable(), findsOneWidget, reason: '$label $k');
    below[k] = rectOf(tester, k);
  }
  final all = {...felt, ...below};
  for (final e in all.entries) {
    expectOnScreen(tester, e.value, '$label ${e.key}');
  }
  final keys = all.keys.toList();
  for (var i = 0; i < keys.length; i++) {
    for (var j = i + 1; j < keys.length; j++) {
      final a = keys[i], b = keys[j];
      // The raise panel's parts and the result's button sit in one box.
      if (a.startsWith('poker-') && b.startsWith('poker-')) continue;
      expectApart(all[a]!, all[b]!, '$label $a / $b');
    }
  }
  if (felt.containsKey('my bet')) {
    for (final e in felt.entries) {
      if (e.key != 'my bet') expectApart(felt['my bet']!, e.value, label);
    }
  }
  expectSymmetric(tester, model, label);
  // Board cards keep a usable size.
  expect(felt['board']!.height, greaterThan(40), reason: '$label board');
  for (final e in find.byType(RichText).evaluate()) {
    final p = e.renderObject! as RenderParagraph;
    expect(
      p.didExceedMaxLines,
      isFalse,
      reason: '$label cut text: ${p.text.toPlainText()}',
    );
  }
}

/// Seat k places after mine mirrors seat n - k across the board's centre
/// line; with an even count the seat opposite me is on that line, at the
/// top.
void expectSymmetric(WidgetTester tester, PokerTableModel model, String label) {
  final n = model.seats;
  final me = model.mySeat;
  final midX = rectOf(tester, 'poker-board').center.dx;
  for (var k = 1; k < n; k++) {
    final a = rectOf(tester, 'poker-seat-${(me + k) % n}');
    final b = rectOf(tester, 'poker-seat-${(me + n - k) % n}');
    expect(
      ((a.center.dx + b.center.dx) / 2 - midX).abs(),
      lessThan(3),
      reason: '$label seats +$k/-$k mirror x',
    );
    expect(
      (a.center.dy - b.center.dy).abs(),
      lessThan(3),
      reason: '$label seats +$k/-$k mirror y',
    );
    if (2 * k < n) {
      expect(a.center.dx, lessThan(midX), reason: '$label +$k on my left');
    }
  }
  // Going round from my left, the seats climb to the top and come back
  // down: each one on the left is higher than the one before.
  for (var k = 2; 2 * k <= n; k++) {
    final prev = rectOf(tester, 'poker-seat-${(me + k - 1) % n}');
    final cur = rectOf(tester, 'poker-seat-${(me + k) % n}');
    expect(
      cur.center.dy,
      lessThanOrEqualTo(prev.center.dy + 0.5),
      reason: '$label seat +$k above +${k - 1}',
    );
  }
}

void main() {
  setUpAll(() async {
    expect(await loadRealFonts(), isTrue, reason: 'SDK Roboto fonts');
  });

  for (final size in sizes) {
    for (final seats in seatCounts) {
      final label =
          '$seats seats at ${size.width.toInt()}x${size.height.toInt()}';

      testWidgets('hand in progress, $label', (tester) async {
        final model = modelOf(facingCalls(seats));
        await pumpTable(tester, model, size: size);
        expect(byKey('poker-action-call'), findsOneWidget);
        checkTable(tester, model, label);
      });

      testWidgets('raise panel open, $label', (tester) async {
        final model = modelOf(facingCalls(seats));
        await pumpTable(tester, model, size: size);
        await tester.tap(byKey('poker-action-raise'));
        await tester.pumpAndSettle();
        expect(byKey('poker-raise-panel'), findsOneWidget);
        checkTable(tester, model, '$label (raise)');
      });

      testWidgets('showdown result, $label', (tester) async {
        final s = stateWithFreshResult(seats);
        final r = s.recentHandResults.single;
        final model = modelOf(
          s,
          pending: [r],
          resultHoleCards: r.shownFor(0)?.cards ?? const [],
        );
        await pumpTable(tester, model, size: size);
        expect(byKey('poker-result'), findsOneWidget);
        checkTable(tester, model, '$label (result)');
      });
    }
  }

  testWidgets('every seat count 2..10 lays out at 360x580 and 700x284', (
    tester,
  ) async {
    for (final size in [const Size(360, 580), const Size(700, 284)]) {
      for (var seats = 2; seats <= 10; seats++) {
        final model = modelOf(facingCalls(seats));
        await pumpTable(tester, model, size: size);
        checkTable(tester, model, '$seats seats at $size');
      }
    }
  });

  testWidgets('10 seats: all-in and folded plates fit', (tester) async {
    var s = newPokerMatch(10, seed: 5);
    // Two players shove, the rest fold to me.
    s = applyPoker(s, const AllInMove());
    s = applyPoker(s, const AllInMove());
    while (s.turn != 0) {
      s = applyPoker(s, const FoldMove());
    }
    final model = modelOf(s);
    await pumpTable(tester, model, size: const Size(360, 580));
    expect(find.text('ALL-IN'), findsNWidgets(2));
    expect(find.text('FOLD'), findsWidgets);
    checkTable(tester, model, '10 seats all-in');
  });
}
