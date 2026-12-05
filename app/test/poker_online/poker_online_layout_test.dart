// The poker lobby with 10 seats and long names, and the online poker table
// with 10 seats (a banner, the turn ring, connection dots), at phone sizes
// with real (Roboto) text widths: nothing overflows, overlaps or is cut,
// and the main buttons are on screen without scrolling.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Card;
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/poker/online_poker_table_source.dart';
import 'package:twentynine/src/ui/poker_online/poker_lobby_screen.dart';

import '../friends/friends_support.dart';
import '../poker/poker_layout_test.dart' show checkTable;
import '../poker/poker_support.dart' show facingCalls;
import '../real_fonts.dart';
import 'poker_online_support.dart';

const sizes = [
  Size(360, 580),
  Size(360, 640),
  Size(412, 915),
  Size(700, 284),
  Size(740, 336),
];

Size screenOf(WidgetTester tester) =>
    tester.view.physicalSize / tester.view.devicePixelRatio;

void expectVisible(WidgetTester tester, Finder f, String why) {
  expect(f.hitTestable(), findsWidgets, reason: why);
  final r = tester.getRect(f.first);
  final screen = screenOf(tester);
  expect(r.left, greaterThanOrEqualTo(-0.5), reason: why);
  expect(r.right, lessThanOrEqualTo(screen.width + 0.5), reason: why);
  expect(r.bottom, lessThanOrEqualTo(screen.height + 0.5), reason: why);
}

List<String> cutTexts(WidgetTester tester, Finder within) => [
  for (final e
      in find
          .descendant(of: within, matching: find.byType(RichText))
          .evaluate())
    if ((e.renderObject! as RenderParagraph).didExceedMaxLines)
      (e.widget as RichText).text.toPlainText(),
];

int now() => DateTime.now().millisecondsSinceEpoch;

void main() {
  setUpAll(() async {
    expect(await loadRealFonts(), isTrue, reason: 'SDK Roboto fonts');
  });

  for (final size in sizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    for (final host in [true, false]) {
      testWidgets('${host ? 'host' : 'guest'} lobby, 10 seats, long names, '
          '$label', (tester) async {
        final base = fullPokerRoom(10, matchNo: 1);
        final room = host
            ? base
            : pokerRoom(matchNo: 1, you: 1, seats: base.seats);
        final h = PokerHarness(
          initial: pokerInRoom(room)
              .copyWith(notice: () => 'The table changed. Try again.'),
        );
        await h.pump(tester, size: size);
        await goTo(tester, '/proom/555123');
        expect(tester.takeException(), isNull);
        for (final k in [host ? 'start-match' : 'ready-toggle', 'leave-room']) {
          expectVisible(tester, byKey(k), '$k at $label');
        }
        if (host) {
          // Portrait: the settings show too; landscape: a short scroll.
          final stepper = byKey('poker-lobby-seats-stepper');
          if (size.height > size.width) {
            expectVisible(tester, stepper, 'stepper at $label');
          } else {
            await tester.scrollUntilVisible(
              find.text('Hard'),
              40,
              scrollable: find.byType(Scrollable).last,
            );
            await tester.pump();
          }
          expectVisible(tester, stepper, 'stepper at $label');
          expectVisible(tester, find.text('Hard'), 'Hard at $label');
        }
        // Every seat can be scrolled into view, and none is cut or overlaps
        // another.
        final rects = <Rect>[];
        for (var i = 0; i < 10; i++) {
          final seat = byKey('pseat-$i');
          await tester.ensureVisible(seat);
          await tester.pump();
          expectVisible(tester, seat, 'seat $i at $label');
          rects.add(tester.getRect(seat));
          expect(cutTexts(tester, seat), isEmpty, reason: 'seat $i at $label');
          final name = byKey('pseat-name-$i');
          final scale =
              tester.getRect(name).height /
              tester.renderObject<RenderBox>(name).size.height;
          expect(scale, greaterThan(0.6), reason: 'name $i at $label');
        }
        for (var i = 0; i < 10; i++) {
          for (var j = i + 1; j < 10; j++) {
            if (i ~/ 2 != j ~/ 2) continue; // other rows scroll apart
            final o = rects[i].intersect(rects[j]);
            expect(
              o.width <= 0.5 || o.height <= 0.5,
              isTrue,
              reason: 'seats $i/$j at $label',
            );
          }
        }
        expect(
          cutTexts(
            tester,
            find.byType(PokerLobbyScreen),
          ).where((t) => t.contains('Seat')),
          isEmpty,
        );
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('online table, 10 seats, my turn with the ring, $label', (
      tester,
    ) async {
      final room = fullPokerRoom(10, status: RoomStatus.playing);
      final s = pokerInRoom(
        room,
        poker: pokerMatchOf(
          facingCalls(10),
          turnDeadline: now() + 25000,
          turnLimitMs: 30000,
        ),
      ).copyWith(rtt: const Duration(milliseconds: 40));
      final h = PokerHarness(initial: s);
      await h.pump(tester, size: size);
      routerOf(tester).go('/proom/555123/table');
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(byKey('poker-turn-ring'), findsOneWidget);
      checkTable(tester, onlinePokerTableModel(s), 'online $label');
      final ring = tester.getRect(byKey('poker-turn-ring'));
      final plate = tester.getRect(byKey('poker-plate-0'));
      expect(
        plate.contains(ring.topLeft) && plate.contains(ring.bottomRight),
        isTrue,
        reason: 'ring inside my plate at $label',
      );
    });

    testWidgets('online table, 10 seats, a banner and a seat away, $label', (
      tester,
    ) async {
      final base = fullPokerRoom(10, status: RoomStatus.playing);
      final seats = [...base.seats]
        ..[0] = pokerHuman(0, 'Rahul', botControlled: true);
      final room = pokerRoom(status: RoomStatus.playing, seats: seats);
      final state = facingCalls(10, me: 2);
      final s = pokerInRoom(
        room,
        poker: pokerMatchOf(
          state,
          turnDeadline: now() + 25000,
          turnLimitMs: 30000,
        ),
      );
      final h = PokerHarness(initial: s);
      await h.pump(tester, size: size);
      routerOf(tester).go('/proom/555123/table');
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(byKey('takeover-banner'), findsOneWidget);
      expectVisible(tester, byKey('im-back'), "I'm back at $label");
      expect(byKey('poker-turn-ring'), findsOneWidget);
      checkTable(tester, onlinePokerTableModel(s), 'banner $label');
      final banner = tester.getRect(byKey('takeover-banner'));
      expectVisible(tester, byKey('takeover-banner'), 'banner at $label');
      // Portrait: above the felt; landscape: at the top of the side panel.
      for (final k in [
        for (var seat = 1; seat < 10; seat++) 'poker-seat-$seat',
        'poker-board',
        'poker-pot',
        'poker-plate-0',
        'poker-hole-cards',
      ]) {
        final o = banner.intersect(tester.getRect(byKey(k)));
        expect(
          o.width <= 0.5 || o.height <= 0.5,
          isTrue,
          reason: 'banner / $k at $label',
        );
      }
    });
  }
}
