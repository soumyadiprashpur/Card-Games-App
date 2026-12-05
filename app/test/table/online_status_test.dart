// The online status fields on the table (app.md §2.3-2.5, §3): host change
// toast, "Ready 2/4" on the hand result, Skip votes, the server's turn
// length for the ring, the reconnect banner's attempt and countdown, and
// rematch votes. Offline draws exactly as before.
import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/online/room_socket.dart' as net;
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/table/online_table_source.dart';
import 'package:twentynine/src/table/table_source.dart';
import 'package:twentynine/src/ui/countdown.dart';
import 'package:twentynine/src/ui/result_panels.dart';

import '../test_helpers.dart';
import '../ui_states.dart';
import 'online_support.dart';

const _rahulLeft = HostChange(
  previousName: 'Rahul',
  name: 'Priya',
  reason: 'left',
  youAreHost: false,
);

MatchState _eastOnTurn() => find2(
  (seed) => playUntil(
    eastBidsPlay(seed, TrumpChoice.hearts),
    (s) => s.turn == Seats.east,
  ),
);

void main() {
  final handOver = firstHandOver();
  final hand = handOver.lastHandResult!.handNumber;

  OnlineMatch paused({List<int> acked = const [1], bool withAck = true}) =>
      statusMatch(
        handOver,
        pauseUntil: nowMs + 15000,
        handAck: withAck
            ? HandAckStatus(hand: hand, acked: acked, needed: const [0, 1, 2])
            : null,
      );

  group('model', () {
    test('hand result: Ready n/m, then waiting for the others', () {
      final before = onlineTableModel(statusState(paused(), handToAck: hand));
      expect(before.awaitingHandAck, isTrue);
      expect(before.online!.handReady, const VoteCount(done: 1, total: 3));

      // I pressed Continue: the controller forgot handToAck, the server
      // has not listed me yet. My own ack counts.
      final m = paused();
      final local = onlineTableModel(
        statusState(m),
        ackedHand: handKey(m, hand),
      );
      expect(local.awaitingHandAck, isTrue);
      expect(local.legal, isEmpty);
      expect(
        local.online!.handReady,
        const VoteCount(done: 2, total: 3, mine: true),
      );

      // The server lists me.
      final server = onlineTableModel(statusState(paused(acked: [0, 1])));
      expect(server.awaitingHandAck, isTrue);
      expect(
        server.online!.handReady,
        const VoteCount(done: 2, total: 3, mine: true),
      );

      // The pause ended: no panel.
      final over = onlineTableModel(
        statusState(statusMatch(handOver)),
        ackedHand: handKey(m, hand),
      );
      expect(over.awaitingHandAck, isFalse);
      expect(over.online!.handReady, isNull);
    });

    test('an older server (no handAck): the panel closes on Continue', () {
      final m = paused(withAck: false);
      final acked = onlineTableModel(
        statusState(m),
        ackedHand: handKey(m, hand),
      );
      expect(acked.awaitingHandAck, isFalse);
      final before = onlineTableModel(statusState(m, handToAck: hand));
      expect(before.awaitingHandAck, isTrue);
      expect(before.online!.handReady, isNull);
    });

    test('skip votes', () {
      final s = southPlays();
      VoteCount? skip(List<int> votes) => onlineTableModel(
        statusState(
          statusMatch(
            s,
            canSkip: true,
            skip: SkipStatus(votes: votes, needed: const [0, 1]),
          ),
        ),
      ).online!.skip;
      expect(skip(const []), const VoteCount(done: 0, total: 2));
      expect(skip(const [1]), const VoteCount(done: 1, total: 2));
      expect(skip(const [0]), const VoteCount(done: 1, total: 2, mine: true));
      expect(skip(const [0, 1])!.complete, isTrue);
      expect(
        onlineTableModel(statusState(statusMatch(s))).online!.skip,
        isNull,
      );
    });

    test("the ring uses the server's turn length", () {
      final s = _eastOnTurn();
      Duration? limit(int? ms) => onlineTableModel(
        statusState(
          statusMatch(s, turnDeadline: nowMs + 10000, turnLimitMs: ms),
        ),
      ).online!.turnLimit;
      expect(limit(20000), const Duration(seconds: 20));
      expect(limit(60000), const Duration(seconds: 60));
      // An older server: the phase-based default.
      expect(limit(null), const Duration(seconds: 30));
    });

    test('rematch votes after the match', () {
      final end = finishedMatch();
      final lobby = statusRoom(status: RoomStatus.lobby, ready: const {1});
      final m = onlineTableModel(statusState(statusMatch(end), room: lobby));
      expect(m.matchOver, isTrue);
      expect(m.online!.rematch, const VoteCount(done: 1, total: 3));
      // Still playing (the room update is to come): no votes yet.
      expect(
        onlineTableModel(statusState(statusMatch(end))).online!.rematch,
        isNull,
      );
    });

    test('the final hand: its result first, then the match result', () {
      final end = finishedMatch();
      final m = statusMatch(end);
      final hand = end.lastHandResult!.handNumber;
      final first = onlineTableModel(statusState(m));
      expect(first.matchOver, isTrue);
      expect(first.awaitingHandAck, isTrue, reason: 'no server pause needed');
      expect(first.online!.handReady, isNull, reason: 'no Ready n/m');
      expect(first.legal, isEmpty);
      final after = onlineTableModel(
        statusState(m),
        ackedHand: handKey(m, hand),
      );
      expect(after.awaitingHandAck, isFalse);
    });

    test('reconnect attempt, next retry and unreachable pass through', () {
      final at = DateTime(2026, 12, 5, 10);
      final m = onlineTableModel(
        statusState(
          statusMatch(southPlays()),
          connection: net.ConnectionStatus.reconnecting,
          reconnectAttempt: 3,
          nextRetryAt: at,
          serverUnreachable: true,
        ),
      ).online!;
      expect(m.reconnectAttempt, 3);
      expect(m.nextRetryAt, at);
      expect(m.serverUnreachable, isTrue);
    });

    test('texts', () {
      expect(reconnectingText(0, null), 'Reconnecting…');
      expect(
        reconnectingText(3, const Duration(milliseconds: 3200)),
        'Reconnecting… attempt 3 · retrying in 4 s',
      );
      expect(reconnectingText(2, Duration.zero), 'Reconnecting… attempt 2');
      expect(
        unreachableDetail(2, const Duration(seconds: 4)),
        'Attempt 2 · retrying in 4 s',
      );
      expect(unreachableDetail(0, null), 'Check your internet connection.');
    });
  });

  group('table', () {
    testWidgets('host change toast, then cleared', (tester) async {
      final room = StatusRoom(
        statusState(statusMatch(southPlays()), hostChange: _rahulLeft),
      );
      await openOnlineTable(tester, room);
      await tester.pump();
      expect(find.text('Rahul left. Priya is now the host.'), findsOneWidget);
      expect(room.calls, contains('clearHostChange'));
      expect(room.current.hostChange, isNull);

      room.emit(
        room.current.copyWith(
          hostChange: () => const HostChange(
            previousName: 'Rahul',
            name: 'Soumya',
            reason: 'disconnected',
            youAreHost: true,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 750));
      expect(
        find.text('Rahul lost connection. You are now the host.'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('host-change')), findsNothing);
    });

    testWidgets('hand result: Ready 1/3, then waiting until the pause ends', (
      tester,
    ) async {
      final room = StatusRoom(statusState(paused(), handToAck: hand));
      await openOnlineTable(tester, room);
      expect(find.byType(HandResultPanel), findsOneWidget);
      final ready = buttonLabelled('Continue · Ready 1/3');
      expect(ready, findsOneWidget);
      expect(enabled(tester, ready), isTrue);

      await tester.tap(ready);
      await tester.pump();
      expect(room.calls, contains('ackHand'));
      expect(find.byType(HandResultPanel), findsOneWidget);
      final waiting = buttonLabelled('Waiting for others (2/3)…');
      expect(waiting, findsOneWidget);
      expect(enabled(tester, waiting), isFalse);

      // The server lists me, then the last player acks: the pause ends.
      room.emit(room.current.copyWith(match: () => paused(acked: [0, 1])));
      await tester.pump();
      expect(find.text('Waiting for others (2/3)…'), findsOneWidget);
      room.emit(room.current.copyWith(match: () => statusMatch(handOver)));
      await tester.pump();
      expect(find.byType(HandResultPanel), findsNothing);
    });

    testWidgets('hand result alone with bots: plain Continue', (tester) async {
      final m = statusMatch(
        handOver,
        pauseUntil: nowMs + 15000,
        handAck: HandAckStatus(hand: hand, acked: const [], needed: const [0]),
      );
      await openOnlineTable(
        tester,
        StatusRoom(statusState(m, handToAck: hand)),
      );
      expect(find.text('Continue'), findsOneWidget);
      expect(find.textContaining('Ready'), findsNothing);
    });

    testWidgets('skip: Skip 1/2, my vote disables it, Skipping…', (
      tester,
    ) async {
      final s = southPlays();
      OnlineRoomState with_(List<int> votes) => statusState(
        statusMatch(
          s,
          canSkip: true,
          skip: SkipStatus(votes: votes, needed: const [0, 1]),
        ),
      );
      final room = StatusRoom(with_(const [1]));
      await openOnlineTable(tester, room);
      final skip = buttonLabelled('Skip 1/2');
      expect(skip, findsOneWidget);
      expect(enabled(tester, skip), isTrue);
      await tester.tap(skip);
      await tester.pump();
      expect(room.calls, contains('skipVote true'));

      room.emit(with_(const [0]));
      await tester.pump();
      expect(enabled(tester, buttonLabelled('Skip 1/2')), isFalse);
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(
        tester
            .widget<Tooltip>(find.byKey(const ValueKey('skip-button')))
            .message,
        'You voted to skip. Waiting for the others (1/2).',
      );

      room.emit(with_(const [0, 1]));
      await tester.pump();
      expect(enabled(tester, buttonLabelled('Skipping…')), isFalse);

      // Nobody voted yet: plain Skip.
      room.emit(with_(const []));
      await tester.pump();
      expect(enabled(tester, buttonLabelled('Skip')), isTrue);
    });

    testWidgets("the ring drains over the server's turn length", (
      tester,
    ) async {
      final s = _eastOnTurn();
      await openOnlineTable(
        tester,
        StatusRoom(
          statusState(
            statusMatch(
              s,
              turnDeadline: DateTime.now().millisecondsSinceEpoch + 10000,
              turnLimitMs: 20000,
            ),
          ),
        ),
      );
      final value = tester
          .widget<CircularProgressIndicator>(
            find.byKey(const ValueKey('turn-ring')),
          )
          .value!;
      // 10 s of 20 s left: half (the old 30 s guess would show a third).
      expect(value, closeTo(0.5, 0.05));
    });

    testWidgets('reconnecting: attempt and a ticking countdown', (
      tester,
    ) async {
      final room = StatusRoom(
        statusState(
          statusMatch(southPlays()),
          connection: net.ConnectionStatus.reconnecting,
          reconnectAttempt: 3,
          nextRetryAt: DateTime.now().add(const Duration(milliseconds: 3900)),
        ),
      );
      await openOnlineTable(tester, room);
      expect(
        find.text('Reconnecting… attempt 3 · retrying in 4 s'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('reconnect-retry')), findsNothing);
      // A second later (real time for the clock, fake time for the timer).
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 1100)),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(
        find.text('Reconnecting… attempt 3 · retrying in 3 s'),
        findsOneWidget,
      );
    });

    testWidgets("can't reach the server: Retry", (tester) async {
      final room = StatusRoom(
        statusState(
          statusMatch(southPlays()),
          connection: net.ConnectionStatus.reconnecting,
          reconnectAttempt: 2,
          nextRetryAt: DateTime.now().add(const Duration(milliseconds: 3900)),
          serverUnreachable: true,
        ),
      );
      await openOnlineTable(tester, room);
      expect(find.text("Can't reach the server"), findsOneWidget);
      expect(find.text('Attempt 2 · retrying in 4 s'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('reconnect-retry')));
      expect(room.calls, contains('retry'));
    });

    testWidgets('the final hand result shows before the match result, '
        'also while reconnecting', (tester) async {
      final end = finishedMatch();
      final r = end.lastHandResult!;
      final room = StatusRoom(
        statusState(
          statusMatch(end),
          connection: net.ConnectionStatus.reconnecting,
        ),
      );
      await openOnlineTable(tester, room, finalHand: true);
      expect(find.byType(HandResultPanel), findsOneWidget);
      expect(find.byType(MatchResultPanel), findsNothing);
      expect(find.text('Hand ${r.handNumber} · final hand'), findsOneWidget);
      // Bid made / missed and the points.
      expect(find.textContaining(RegExp(r' (made|missed) \d+: ')), findsOne);
      expect(find.textContaining('Points: your team'), findsOneWidget);
      expect(
        find.text("Continue comes back once you're reconnected."),
        findsNothing,
      );
      final b = buttonLabelled('Continue');
      expect(enabled(tester, b), isTrue);
      await tester.tap(b);
      await tester.pump();
      expect(find.byType(MatchResultPanel), findsOneWidget);
      expect(find.byType(HandResultPanel), findsNothing);
      expect(room.calls, isNot(contains('ackHand')), reason: 'nothing sent');
    });

    testWidgets('match result: Rematch 1/3', (tester) async {
      final room = StatusRoom(
        statusState(
          statusMatch(finishedMatch()),
          room: statusRoom(status: RoomStatus.lobby, ready: const {1}),
        ),
      );
      await openOnlineTable(tester, room);
      expect(find.byType(MatchResultPanel), findsOneWidget);
      final b = buttonLabelled('Rematch 1/3');
      expect(enabled(tester, b), isTrue);
      await tester.tap(b);
      await tester.pump();
      expect(room.calls, contains('rematch'));

      // My vote in (the result is still up for a moment): disabled.
      room.emit(
        room.current.copyWith(
          room: () => statusRoom(status: RoomStatus.lobby, ready: const {0, 1}),
        ),
      );
      await tester.pump();
      expect(enabled(tester, buttonLabelled('Rematch 2/3')), isFalse);
    });
  });

  group('offline unchanged', () {
    testWidgets('no online extras; Skip, Continue, Play again as before', (
      tester,
    ) async {
      await openTable(tester, southPlays());
      final c = containerOf(tester);
      expect(c.read(tableModelProvider).online, isNull);
      expect(find.text('Skip'), findsOneWidget);
      expect(find.byIcon(Icons.skip_next), findsOneWidget);
      await tester.pumpWidget(const SizedBox());

      await openTable(tester, handOver);
      expect(find.text('Continue'), findsOneWidget);
      expect(find.textContaining('Ready'), findsNothing);
      expect(find.textContaining('Waiting for others'), findsNothing);
      await tester.pumpWidget(const SizedBox());

      final end = finishedMatch();
      setScreen(tester, portrait);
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
      expect(find.text('Continue'), findsOneWidget);
      await tester.tap(find.text('Continue'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Play again'), findsOneWidget);
      expect(find.textContaining('Rematch'), findsNothing);
    });
  });
}
