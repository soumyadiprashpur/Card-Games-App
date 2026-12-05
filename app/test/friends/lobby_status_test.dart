// The lobby's status lines (app.md §2.3): when the room closes, the host
// change toast, and the reconnect line with its attempt and countdown.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/online/room_socket.dart';
import 'package:twentynine/src/ui/countdown.dart';
import 'package:twentynine/src/ui/theme.dart';

import 'friends_support.dart';

/// [base] with the server's close times (server epoch ms; no clock offset
/// in these tests).
RoomSnapshot withCloses(RoomSnapshot base, {int? idle, int? expires}) =>
    RoomSnapshot(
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
      expiresAt: expires,
    );

int inMinutes(double m) =>
    DateTime.now().millisecondsSinceEpoch + (m * 60000).round();

Future<FriendsHarness> openLobby(WidgetTester tester, OnlineRoomState s) async {
  final h = FriendsHarness(initial: s);
  await h.pump(tester);
  await goTo(tester, '/room/482913');
  return h;
}

void main() {
  final room = roomWith(
    seats: [human(0, 'Rahul'), human(1, 'Priya'), emptySeat(2), emptySeat(3)],
  );

  group('room closes', () {
    test('texts', () {
      expect(roomClosingText(const Duration(minutes: 31)), isNull);
      expect(roomClosingText(null), isNull);
      expect(
        roomClosingText(
          const Duration(minutes: 13, seconds: 10),
          because: 'idle',
        ),
        'Room closes in 14 min if nobody starts.',
      );
      expect(
        roomClosingText(
          const Duration(minutes: 5),
          because: 'idle',
          postMatch: true,
        ),
        'Room closes in 5 min if nobody starts a rematch.',
      );
      expect(
        roomClosingText(const Duration(minutes: 20), because: 'expired'),
        'Room closes in 20 min (rooms last 12 hours).',
      );
      expect(
        roomClosingText(const Duration(seconds: 20), because: 'idle'),
        'Room closes in less than a minute if nobody starts.',
      );
    });

    testWidgets('idle: "Room closes in 14 min if nobody starts."', (
      tester,
    ) async {
      await openLobby(
        tester,
        inRoom(
          withCloses(room, idle: inMinutes(13.9), expires: inMinutes(600)),
        ),
      );
      expect(
        find.text('Room closes in 14 min if nobody starts.'),
        findsOneWidget,
      );
    });

    testWidgets('age limit first: says so', (tester) async {
      await openLobby(
        tester,
        inRoom(withCloses(room, idle: inMinutes(25), expires: inMinutes(9.5))),
      );
      expect(
        find.text('Room closes in 10 min (rooms last 12 hours).'),
        findsOneWidget,
      );
    });

    testWidgets('more than 30 min away (or unknown): nothing', (tester) async {
      final h = await openLobby(
        tester,
        inRoom(withCloses(room, idle: inMinutes(45))),
      );
      expect(find.byKey(const ValueKey('room-closes')), findsNothing);
      h.fake.emit(inRoom(room));
      await tester.pump();
      expect(find.byKey(const ValueKey('room-closes')), findsNothing);
    });
  });

  testWidgets('host change toast in the lobby, shown once', (tester) async {
    final h = await openLobby(tester, inRoom(room));
    h.fake.emit(
      h.fake.current.copyWith(
        hostChange: () => const HostChange(
          previousName: 'Priya',
          name: 'Rahul',
          reason: 'left',
          youAreHost: true,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
    expect(find.text('Priya left. You are now the host.'), findsOneWidget);
    expect(h.fake.current.hostChange, isNull);
    // Themed (maroon / gold) and floating, not the light Material default.
    final bar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(bar.backgroundColor, Royal.velvetDark);
    expect(bar.behavior, SnackBarBehavior.floating);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Priya left. You are now the host.'), findsNothing);
  });

  testWidgets('reconnecting: attempt and countdown; unreachable variant', (
    tester,
  ) async {
    final h = await openLobby(tester, inRoom(room));
    h.fake.emit(
      h.fake.current.copyWith(
        connection: ConnectionStatus.reconnecting,
        reconnectAttempt: 3,
        nextRetryAt: () =>
            DateTime.now().add(const Duration(milliseconds: 3900)),
      ),
    );
    await tester.pump();
    expect(
      find.text('Reconnecting… attempt 3 · retrying in 4 s'),
      findsOneWidget,
    );
    h.fake.emit(
      h.fake.current.copyWith(
        serverUnreachable: true,
        nextRetryAt: () =>
            DateTime.now().add(const Duration(milliseconds: 3900)),
      ),
    );
    await tester.pump();
    expect(
      find.text("Can't reach the server. Attempt 3 · retrying in 4 s"),
      findsOneWidget,
    );
    await tester.tap(find.text('Retry'));
    expect(h.fake.calls, contains('reconnectNow'));
  });
}
