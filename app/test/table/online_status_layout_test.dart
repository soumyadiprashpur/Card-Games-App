// The new online status texts at phone sizes with real (Roboto) widths:
// Ready n/m and Waiting for others, Skip votes, the reconnect banner, the
// rematch count, the host toast, and the lobby's closing / reconnect lines.
// Nothing overflows, nothing is cut, buttons stay on screen.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/online/room_socket.dart' as net;
import 'package:twentynine/src/ui/bid_controls.dart';
import 'package:twentynine/src/ui/hand_view.dart';
import 'package:twentynine/src/ui/table_actions.dart';
import 'package:twentynine/src/ui/theme.dart';

import '../friends/friends_support.dart';
import '../real_fonts.dart';
import 'online_support.dart';

const _sizes = [Size(360, 580), Size(700, 284), Size(390, 844), Size(740, 336)];

const _long = [
  'Soumyadip Mandal',
  'Priyanka Chatterjee',
  'Bartholomew Fitzgerald',
  'Venkataraghavan Subramanian',
];

/// Every text that is cut short (ellipsis or lost lines).
List<String> _cut(WidgetTester tester) => [
  for (final e in find.byType(RichText).evaluate())
    if ((e.renderObject! as RenderParagraph).didExceedMaxLines)
      (e.widget as RichText).text.toPlainText(),
];

void _expectVisible(WidgetTester tester, Finder f, Size size, String why) {
  expect(f, findsWidgets, reason: why);
  final r = tester.getRect(f.first);
  expect(r.left, greaterThanOrEqualTo(-0.01), reason: '$why: $r');
  expect(r.top, greaterThanOrEqualTo(-0.01), reason: '$why: $r');
  expect(r.right, lessThanOrEqualTo(size.width + 0.01), reason: '$why: $r');
  expect(r.bottom, lessThanOrEqualTo(size.height + 0.01), reason: '$why: $r');
}

void main() {
  setUpAll(() async {
    expect(await loadRealFonts(), isTrue, reason: 'SDK Roboto fonts');
  });

  final handOver = firstHandOver();
  final hand = handOver.lastHandResult!.handNumber;
  final plays = southPlays();
  final room4 = statusRoom(names: _long);

  OnlineMatch paused(List<int> acked) => statusMatch(
    handOver,
    pauseUntil: nowMs + 600000,
    handAck: HandAckStatus(
      hand: hand,
      acked: acked,
      needed: const [0, 1, 2, 3],
    ),
  );
  OnlineMatch skipping(List<int> votes) => statusMatch(
    plays,
    canSkip: true,
    skip: SkipStatus(votes: votes, needed: const [0, 1, 2, 3]),
  );

  // name -> (state, a text that must show uncut, a button that must show)
  final cases = <String, (OnlineRoomState Function(), String, String?)>{
    'ready 2/4': (
      () => statusState(paused(const [1, 2]), room: room4, handToAck: hand),
      'Continue · Ready 2/4',
      'Continue · Ready 2/4',
    ),
    'waiting 3/4': (
      () => statusState(paused(const [0, 1, 2]), room: room4),
      'Waiting for others (3/4)…',
      'Waiting for others (3/4)…',
    ),
    'skip 3/4': (
      () => statusState(skipping(const [1, 2, 3]), room: room4),
      'Skip 3/4',
      'Skip 3/4',
    ),
    'skipping': (
      () => statusState(skipping(const [0, 1, 2, 3]), room: room4),
      'Skipping…',
      'Skipping…',
    ),
    'reconnecting': (
      () => statusState(
        statusMatch(plays),
        room: room4,
        connection: net.ConnectionStatus.reconnecting,
        reconnectAttempt: 12,
        nextRetryAt: DateTime.now().add(const Duration(seconds: 15)),
      ),
      'Reconnecting… attempt 12 · retrying in 15 s',
      'Leave',
    ),
    "can't reach": (
      () => statusState(
        statusMatch(
          plays,
          turnDeadline: DateTime.now().millisecondsSinceEpoch + 25000,
        ),
        room: room4,
        connection: net.ConnectionStatus.reconnecting,
        reconnectAttempt: 12,
        nextRetryAt: DateTime.now().add(const Duration(seconds: 15)),
        serverUnreachable: true,
      ),
      "Can't reach the server",
      'Retry',
    ),
    'rematch 2/4': (
      () => statusState(
        statusMatch(finishedMatch()),
        room: statusRoom(
          names: _long,
          status: RoomStatus.lobby,
          ready: const {1, 3},
        ),
      ),
      'Rematch 2/4',
      'Rematch 2/4',
    ),
    'host toast': (
      () => statusState(
        statusMatch(plays),
        room: room4,
        hostChange: const HostChange(
          previousName: 'Venkataraghavan Subramanian',
          name: 'Bartholomew Fitzgerald',
          reason: 'disconnected',
          youAreHost: false,
        ),
      ),
      'Venkataraghavan Subramanian lost connection. '
          'Bartholomew Fitzgerald is now the host.',
      null,
    ),
  };

  for (final size in _sizes) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('online table status fits at $tag', (tester) async {
      for (final MapEntry(key: name, value: (state, text, button))
          in cases.entries) {
        final room = StatusRoom(state());
        await openOnlineTable(tester, room, size: size);
        await tester.pump(const Duration(milliseconds: 800));
        expect(tester.takeException(), isNull, reason: '$name at $tag');
        expect(find.text(text), findsOneWidget, reason: '$name at $tag');
        if (button != null) {
          _expectVisible(
            tester,
            find.ancestor(
              of: find.text(button),
              matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
            ),
            size,
            '$name: $button at $tag',
          );
        }
        // Texts that must never be cut (a scaled-down label is fine).
        expect(
          _cut(tester).where((t) => t == text),
          isEmpty,
          reason: '$name at $tag',
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 5));
      }
    });

    testWidgets('host banner sits above the table at $tag', (tester) async {
      final room = StatusRoom(
        statusState(
          statusMatch(plays),
          room: room4,
          hostChange: const HostChange(
            previousName: 'Venkataraghavan Subramanian',
            name: 'Bartholomew Fitzgerald',
            reason: 'disconnected',
            youAreHost: false,
          ),
        ),
      );
      await openOnlineTable(tester, room, size: size);
      await tester.pump(const Duration(milliseconds: 800));
      expect(tester.takeException(), isNull);
      // A themed banner, not a Material SnackBar.
      expect(find.byType(SnackBar), findsNothing);
      final banner = find.byKey(const ValueKey('host-change'));
      expect(banner, findsOneWidget);
      final box = tester.widget<Container>(banner).decoration! as BoxDecoration;
      expect(box.color, Royal.velvetDark);
      final b = tester.getRect(banner);
      _expectVisible(tester, banner, size, 'banner at $tag');
      // It never covers the hand or the action area.
      final covered = [
        ...find.byType(HandView).evaluate(),
        ...find.byType(PlayButtons).evaluate(),
        ...find.byType(PlayButtonColumn).evaluate(),
        ...find.byType(BidControls).evaluate(),
      ];
      expect(find.byType(HandView), findsWidgets);
      for (final e in covered) {
        final r = tester.getRect(find.byElementPredicate((x) => x == e));
        expect(
          b.overlaps(r),
          isFalse,
          reason: '${e.widget.runtimeType} $r under banner $b at $tag',
        );
      }
      // Gone after the toast time; the table gets its room back.
      await tester.pump(const Duration(seconds: 5));
      expect(banner, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('lobby status lines fit at $tag', (tester) async {
      final room = withCloses(
        roomWith(
          seats: [
            human(0, 'Rahulkumar Sen'),
            human(1, 'Abcdefghijklmnop', ready: true),
            human(2, 'Priyanka Banerji', ready: true),
            human(3, 'Mmmmmmmmmmmmmmmm'),
          ],
          matchNo: 2,
          teamWins: [1, 1],
        ),
        idle: DateTime.now().millisecondsSinceEpoch + 14 * 60000 - 30000,
      );
      final h = FriendsHarness(initial: inRoom(room));
      await h.pump(tester, size: size);
      await goTo(tester, '/room/482913');
      const closes = 'Room closes in 14 min if nobody starts a rematch.';
      expect(tester.takeException(), isNull);
      // The buttons stay on screen; the note sits under them.
      for (final label in ['Start rematch', 'Leave room']) {
        _expectVisible(tester, find.text(label), size, '$label at $tag');
      }
      await tester.scrollUntilVisible(
        find.text(closes),
        50,
        scrollable: find
            .descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(find.text(closes));
      await tester.pumpAndSettle();
      expect(find.text(closes), findsOneWidget);
      _expectVisible(tester, find.text(closes), size, 'closes at $tag');
      expect(_cut(tester).where((t) => t.contains('Room closes')), isEmpty);
      // Back to the top, where the connection line shows.
      await tester.drag(find.byType(ListView).last, const Offset(0, 2000));
      await tester.pumpAndSettle();

      h.fake.emit(
        h.fake.current.copyWith(
          connection: net.ConnectionStatus.reconnecting,
          reconnectAttempt: 12,
          serverUnreachable: true,
          nextRetryAt: () => DateTime.now().add(const Duration(seconds: 15)),
          hostChange: () => const HostChange(
            previousName: 'Mmmmmmmmmmmmmmmm',
            name: 'Priyanka Banerji',
            reason: 'left',
            youAreHost: false,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));
      expect(tester.takeException(), isNull);
      expect(
        find.text("Can't reach the server. Attempt 12 · retrying in 15 s"),
        findsOneWidget,
      );
      expect(
        find.text('Mmmmmmmmmmmmmmmm left. Priyanka Banerji is now the host.'),
        findsOneWidget,
      );
      expect(_cut(tester).where((t) => t.contains("Can't reach")), isEmpty);
      _expectVisible(tester, find.text('Retry'), size, 'Retry at $tag');
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });
  }
}

RoomSnapshot withCloses(RoomSnapshot base, {int? idle}) => RoomSnapshot(
  roomId: base.roomId,
  code: base.code,
  status: base.status,
  hostPlayerId: base.hostPlayerId,
  botDifficulty: base.botDifficulty,
  youPlayerId: base.youPlayerId,
  youSeat: base.youSeat,
  seats: base.seats,
  teamWins: base.teamWins,
  matchNo: base.matchNo,
  idleClosesAt: idle,
);
