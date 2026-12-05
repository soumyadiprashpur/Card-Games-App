// The online poker screens with a fake room controller: the poker friends
// hub (create with a seat count, join by code, game-aware routing), the
// poker lobby (host controls incl. setSeats and room_full, guests' Ready,
// rematch votes), the online table (a move, the turn ring, the banners,
// hand results and the hand ack, busted players watching, match end back
// to the lobby, Leave) and "Rejoin room" for poker and 29 rooms.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Card;
import 'package:poker_engine/poker_engine.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/online_store.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/online/room_socket.dart';
import 'package:twentynine/src/poker/online_poker_table_source.dart';
import 'package:twentynine/src/poker/ui/poker_table_screen.dart';
import 'package:twentynine/src/ui/friends/friends_providers.dart'
    show formatRoomCode;
import 'package:twentynine/src/ui/friends/lobby_screen.dart' show LobbyScreen;
import 'package:twentynine/src/ui/friends/room_guard.dart';
import 'package:twentynine/src/ui/poker_online/poker_lobby_screen.dart';

import '../friends/friends_support.dart';
import '../poker/poker_support.dart'
    show facingCalls, newPokerMatch, playPokerUntil, stateWithFreshResult;
import 'poker_online_support.dart';

/// Pumps a few frames (the turn ring animates, so no pumpAndSettle on the
/// table).
Future<void> frames(WidgetTester tester, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

int now() => DateTime.now().millisecondsSinceEpoch;

void main() {
  group('poker friends hub', () {
    testWidgets('creates a room with the chosen players and bots', (
      tester,
    ) async {
      final h = PokerHarness();
      h.fake.roomOnSuccess = pokerRoom(count: 8, bots: BotDifficulty.hard);
      await h.pump(tester);
      await goTo(tester, '/poker/friends');
      expect(find.text('Poker with friends'), findsOneWidget);
      expect(
        find.text('Pick 2 to 10 players. Bots fill the empty seats.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Create a room'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(byKey('poker-seats-value')).data,
        '$defaultPokerSeats',
      );
      await tester.tap(byKey('poker-seats-plus'));
      await tester.pump();
      await tester.tap(byKey('poker-seats-plus'));
      await tester.pump();
      await tester.tap(byKey('bots-hard'));
      await tester.pump();
      expect(tester.widget<Text>(byKey('poker-seats-value')).data, '8');
      await tester.tap(byKey('poker-create-confirm'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('createPokerRoom(hard,8)'));
      expect(locationOf(tester), '/proom/555123');
      expect(find.byType(PokerLobbyScreen), findsOneWidget);
      expect(find.text('1 of 8 seats taken'), findsOneWidget);
      for (var i = 0; i < 8; i++) {
        expect(byKey('pseat-$i'), findsOneWidget);
      }
    });

    testWidgets('the seat count stays within 2..10', (tester) async {
      final h = PokerHarness();
      await h.pump(tester);
      await goTo(tester, '/poker/friends');
      await tester.tap(find.text('Create a room'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        await tester.tap(byKey('poker-seats-plus'), warnIfMissed: false);
        await tester.pump();
      }
      await tester.pump();
      expect(tester.widget<Text>(byKey('poker-seats-value')).data, '10');
      for (var i = 0; i < 12; i++) {
        await tester.tap(byKey('poker-seats-minus'), warnIfMissed: false);
        await tester.pump();
      }
      await tester.pump();
      expect(tester.widget<Text>(byKey('poker-seats-value')).data, '2');
    });

    testWidgets('a 29 code joined from the poker hub opens the 29 lobby', (
      tester,
    ) async {
      final h = PokerHarness();
      h.fake.roomOnSuccess = roomWith();
      await h.pump(tester);
      await goTo(tester, '/poker/friends');
      await tester.enterText(byKey('code-field'), '482913');
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('joinRoom(482913)'));
      expect(locationOf(tester), '/room/482913');
    });

    testWidgets('a poker code joined from the 29 hub opens the poker lobby', (
      tester,
    ) async {
      final h = PokerHarness();
      h.fake.roomOnSuccess = pokerRoom(
        you: 1,
        seats: [pokerHuman(0, 'Priya'), pokerHuman(1, 'Rahul'), emptySeat(2)],
      );
      await h.pump(tester);
      await goTo(tester, '/friends');
      await tester.enterText(byKey('code-field'), '555123');
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('joinRoom(555123)'));
      expect(locationOf(tester), '/proom/555123');
      expect(find.text('Priya'), findsOneWidget);
    });

    testWidgets('Back from the poker hub returns to the poker hub', (
      tester,
    ) async {
      final h = PokerHarness();
      await h.pump(tester);
      await goTo(tester, '/poker/friends');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(locationOf(tester), '/poker');
    });
  });

  group('game-aware room routes', () {
    test('roomRouteFor answers the poker routes for a poker room', () {
      final playing = pokerRoom(status: RoomStatus.playing);
      expect(
        roomRouteFor(pokerInRoom(playing), onTable: false),
        '/proom/555123/table',
      );
      expect(roomRouteFor(pokerInRoom(playing), onTable: true), isNull);
      // Lobby status on the table, no match: the lobby.
      expect(
        roomRouteFor(pokerInRoom(pokerRoom()), onTable: true),
        '/proom/555123',
      );
      // The finished match stays until my rematch vote (or done flag).
      final over = pokerMatchOf(playPokerUntil(newPokerMatch(3), (_) => false));
      expect(over.matchOver, isTrue);
      final lobby = pokerRoom(matchNo: 1);
      final s = pokerInRoom(lobby, poker: over);
      expect(s.awaitingRematchVote, isTrue);
      expect(roomRouteFor(s, onTable: true), isNull);
      expect(
        roomRouteFor(s, onTable: true, resultDone: pokerMatchKey(over)),
        '/proom/555123',
      );
      final voted = pokerRoom(
        matchNo: 1,
        seats: [pokerHuman(0, 'Rahul', ready: true), emptySeat(1)],
      );
      expect(
        roomRouteFor(pokerInRoom(voted, poker: over), onTable: true),
        '/proom/555123',
      );
      // A mid-match snapshot with a lobby room racing ahead: stay.
      final mid = pokerMatchOf(facingCalls(3));
      expect(
        roomRouteFor(pokerInRoom(lobby, poker: mid), onTable: true),
        isNull,
      );
      expect(roomLobbyPath('1', game: OnlineGame.poker), '/proom/1');
      expect(roomLobbyPath('1'), '/room/1');
    });

    testWidgets('a poker room on the 29 route moves to the poker lobby', (
      tester,
    ) async {
      final h = PokerHarness(initial: pokerInRoom(pokerRoom()));
      await h.pump(tester);
      await goTo(tester, '/room/555123');
      expect(locationOf(tester), '/proom/555123');
      expect(find.byType(PokerLobbyScreen), findsOneWidget);
    });

    testWidgets('a 29 room on the poker route moves to the 29 lobby', (
      tester,
    ) async {
      final h = PokerHarness(initial: inRoom(roomWith()));
      await h.pump(tester);
      await goTo(tester, '/proom/482913');
      expect(locationOf(tester), '/room/482913');
    });

    for (final poker in [true, false]) {
      testWidgets('an old save without the game: Rejoin room opens the '
          '${poker ? 'poker' : '29'} lobby', (tester) async {
        final code = poker ? '555123' : '482913';
        final h = PokerHarness(
          activeRoom: ActiveRoom(
            roomId: 'r',
            roomCode: code,
            serverUrl: 'ws://x/ws',
            joinedAt: DateTime(2026),
          ),
        );
        await h.pump(tester);
        await frames(tester);
        final label =
            'Rejoin room ${code.substring(0, 3)} ${code.substring(3)}';
        await tester.tap(find.text(label));
        await frames(tester);
        // The saved room does not record its game: the 29 route first.
        expect(locationOf(tester), '/room/$code');
        h.fake.emit(
          h.fake.current.copyWith(
            resuming: false,
            room: () => poker ? pokerRoom() : roomWith(),
          ),
        );
        await frames(tester);
        final lobby = poker ? '/proom/$code' : '/room/$code';
        expect(locationOf(tester), lobby);
        // Now the game is known: Home's Rejoin goes straight there, and so
        // do the game hubs'.
        for (final hub in ['/', '/poker', '/29']) {
          await goTo(tester, hub);
          await tester.tap(find.text(label));
          await frames(tester);
          expect(locationOf(tester), lobby, reason: hub);
        }
      });
    }
  });

  group('rejoin at launch with the game saved', () {
    for (final poker in [true, false]) {
      final code = poker ? '555123' : '482913';
      final lobby = poker ? '/proom/$code' : '/room/$code';
      for (final from in ['/', '/poker', '/29']) {
        testWidgets(
          'a ${poker ? 'poker' : '29'} room saved and relaunched: Rejoin '
          'on ${from == '/' ? 'Home' : from} goes straight to $lobby',
          (tester) async {
            // What the controller saved, read back as from disk.
            final saved = ActiveRoom(
              roomId: 'r',
              roomCode: code,
              seat: 1,
              serverUrl: 'ws://x/ws',
              joinedAt: DateTime(2026),
              game: poker ? OnlineGame.poker : OnlineGame.twentyNine,
            );
            final h = PokerHarness(
              activeRoom: ActiveRoom.fromJson(saved.toJson()),
            );
            await h.pump(tester);
            await frames(tester);
            // Launch opens Home (the picker), never a room route by itself.
            expect(locationOf(tester), '/');
            if (from != '/') await goTo(tester, from);
            final label =
                'Rejoin room ${code.substring(0, 3)} ${code.substring(3)}';
            await tester.tap(find.text(label));
            await frames(tester);
            // Straight to the right lobby before the room arrives: its own
            // "Rejoining room…" screen, not the other game's.
            expect(locationOf(tester), lobby);
            expect(
              find.text('Rejoining room ${formatRoomCode(code)}…'),
              findsOneWidget,
            );
            expect(
              find.byType(PokerLobbyScreen),
              poker ? findsOneWidget : findsNothing,
            );
            expect(
              find.byType(LobbyScreen),
              poker ? findsNothing : findsOneWidget,
            );
            h.fake.emit(
              h.fake.current.copyWith(
                resuming: false,
                room: () => poker ? pokerRoom() : roomWith(),
              ),
            );
            await frames(tester);
            expect(locationOf(tester), lobby);
          },
        );
      }
    }
  });

  group('poker lobby', () {
    final hostRoom = pokerRoom(
      seats: [
        pokerHuman(0, 'Rahul', wins: 2),
        pokerHuman(1, 'Priya', ready: true),
        pokerBot(2),
        emptySeat(3),
        emptySeat(4),
        emptySeat(5),
      ],
    );

    testWidgets('host: seats, players, bots and start', (tester) async {
      final h = PokerHarness(initial: pokerInRoom(hostRoom));
      await h.pump(tester);
      await goTo(tester, '/proom/555123');
      expect(find.text('Poker · 555 123'), findsOneWidget);
      expect(find.text('2 of 6 seats taken'), findsOneWidget);
      expect(find.text('Seat 1 · Host · 2 wins'), findsOneWidget);
      expect(find.text('Seat 2 · Ready'), findsOneWidget);
      expect(find.text('Seat 3 · Bot (Easy)'), findsOneWidget);
      expect(find.text('Seat 4 · Easy bot if empty'), findsOneWidget);

      await tester.tap(byKey('poker-seats-plus'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('setSeats(7)'));

      // Fewer seats than players: the server refuses with room_full.
      h.fake.results['setSeats'] = friendlyError(ErrorCode.roomFull);
      await tester.tap(byKey('poker-seats-minus'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('setSeats(5)'));
      expect(find.text(seatsFullText(5, 2)), findsOneWidget);

      await tester.tap(find.text('Hard'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('setBots(hard)'));

      await tester.tap(byKey('clear-bots'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('kick(2)'));

      await tester.tap(byKey('pseat-1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove from room'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('kick(1)'));

      await tester.tap(byKey('pseat-4'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move here'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('swap(0,4)'));

      await tester.tap(byKey('share-invite'));
      await tester.pumpAndSettle();
      expect(h.share.shared.single.$1, contains('Room code: 555 123'));
      expect(h.share.shared.single.$1, contains('poker'));

      await tester.tap(byKey('start-match'));
      await tester.pumpAndSettle();
      expect(find.text('Start with 3 bots?'), findsOneWidget);
      await tester.tap(byKey('bots-start-confirm'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('start'));

      // The match starts: the table opens.
      h.fake.emit(
        pokerInRoom(
          pokerRoom(seats: hostRoom.seats, status: RoomStatus.playing),
          poker: pokerMatchOf(facingCalls(6)),
        ),
      );
      await frames(tester);
      expect(locationOf(tester), '/proom/555123/table');
      expect(find.byType(PokerTableScreen), findsOneWidget);
    });

    testWidgets('host: Start waits for a guest who is not ready', (
      tester,
    ) async {
      final room = pokerRoom(
        seats: [pokerHuman(0, 'Rahul'), pokerHuman(1, 'Priya'), emptySeat(2)],
      );
      final h = PokerHarness(initial: pokerInRoom(room));
      await h.pump(tester);
      await goTo(tester, '/proom/555123');
      expect(find.text('Waiting for Priya to be ready.'), findsOneWidget);
      expect(isEnabled(tester, buttonWith('Start match')), isFalse);
    });

    testWidgets('guest: Ready, and rematch votes after a match', (
      tester,
    ) async {
      final room = pokerRoom(
        you: 1,
        seats: [pokerHuman(0, 'Priya'), pokerHuman(1, 'Rahul'), emptySeat(2)],
      );
      final h = PokerHarness(initial: pokerInRoom(room));
      await h.pump(tester);
      await goTo(tester, '/proom/555123');
      expect(byKey('start-match'), findsNothing);
      expect(byKey('poker-seats-plus'), findsNothing);
      expect(find.text('Players: 3'), findsOneWidget);
      await tester.tap(find.text("I'm ready"));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('setReady(true)'));

      h.fake.emit(
        pokerInRoom(
          pokerRoom(
            you: 1,
            matchNo: 1,
            seats: [
              pokerHuman(0, 'Priya', ready: true, wins: 1),
              pokerHuman(1, 'Rahul'),
              emptySeat(2),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Rematch votes: 1 of 2'), findsOneWidget);
      expect(find.text('Ready for a rematch'), findsOneWidget);
      expect(find.text('Seat 1 · Host · Ready · 1 win'), findsOneWidget);
    });
  });

  group('online poker table', () {
    Future<PokerHarness> openTable(
      WidgetTester tester,
      OnlineRoomState s,
    ) async {
      final h = PokerHarness(initial: s);
      await h.pump(tester);
      routerOf(tester).go('/proom/555123/table');
      await frames(tester);
      expect(find.byType(PokerTableScreen), findsOneWidget);
      return h;
    }

    RoomSnapshot playing({List<RoomSeat>? seats}) => pokerRoom(
      status: RoomStatus.playing,
      seats:
          seats ??
          [
            pokerHuman(0, 'Rahul'),
            pokerHuman(1, 'Priya'),
            for (var i = 2; i < 6; i++) pokerBot(i),
          ],
    );

    testWidgets('a move, the turn ring, names and connection dots', (
      tester,
    ) async {
      final s = facingCalls(6);
      final h = await openTable(
        tester,
        pokerInRoom(
          playing(),
          poker: pokerMatchOf(
            s,
            turnDeadline: now() + 20000,
            turnLimitMs: 30000,
          ),
        ),
      );
      expect(byKey('poker-turn-ring'), findsOneWidget);
      expect(byKey('my-turn-seconds'), findsOneWidget);
      expect(find.textContaining('Room 555 123'), findsOneWidget);
      expect(find.text('Priya'), findsOneWidget);
      expect(find.text('Bot 3'), findsOneWidget);
      expect(byKey('poker-link-1-on'), findsOneWidget);
      expect(byKey('poker-link-0-on'), findsOneWidget);
      expect(find.byKey(const ValueKey('poker-link-2-on')), findsNothing);
      await tester.tap(byKey('poker-action-call'));
      await frames(tester, 2);
      expect(h.fake.calls, contains('playPoker(call)'));

      // Priya drops: her dot turns off.
      h.fake.emit(
        h.fake.current.copyWith(
          room: () => playing(
            seats: [
              pokerHuman(0, 'Rahul'),
              pokerHuman(1, 'Priya', connected: false),
              for (var i = 2; i < 6; i++) pokerBot(i),
            ],
          ),
        ),
      );
      await frames(tester, 2);
      expect(byKey('poker-link-1-off'), findsOneWidget);
    });

    testWidgets('reconnecting, not connected, back online', (tester) async {
      final h = await openTable(
        tester,
        pokerInRoom(playing(), poker: pokerMatchOf(facingCalls(6))),
      );
      expect(byKey('reconnect-banner'), findsNothing);
      h.fake.emit(
        h.fake.current.copyWith(
          connection: ConnectionStatus.reconnecting,
          reconnectAttempt: 2,
        ),
      );
      await frames(tester, 2);
      expect(byKey('reconnect-banner'), findsOneWidget);
      expect(find.textContaining('Reconnecting… attempt 2'), findsOneWidget);
      // Nothing to press while offline; dots read unknown.
      expect(byKey('poker-link-1-unknown'), findsOneWidget);
      expect(byKey('poker-action-call'), findsNothing);
      expect(byKey('poker-waiting'), findsOneWidget);

      h.fake.emit(
        h.fake.current.copyWith(connection: ConnectionStatus.stopped),
      );
      await frames(tester, 2);
      expect(find.text('Not connected'), findsOneWidget);
      await tester.tap(byKey('reconnect-retry'));
      await frames(tester, 1);
      expect(h.fake.calls, contains('retry'));

      h.fake.emit(h.fake.current.copyWith(connection: ConnectionStatus.online));
      await frames(tester, 2);
      expect(byKey('back-online'), findsOneWidget);
      await frames(tester, 20);
      expect(byKey('back-online'), findsNothing);
    });

    testWidgets("a bot playing for me: I'm back; the host-change notice", (
      tester,
    ) async {
      final h = await openTable(
        tester,
        pokerInRoom(
          playing(
            seats: [
              pokerHuman(0, 'Rahul', botControlled: true),
              pokerHuman(1, 'Priya'),
              for (var i = 2; i < 6; i++) pokerBot(i),
            ],
          ),
          poker: pokerMatchOf(facingCalls(6, me: 1), me: 0),
        ),
      );
      expect(find.text('A bot is playing for you.'), findsOneWidget);
      await tester.tap(byKey('im-back'));
      await frames(tester, 2);
      expect(h.fake.calls, contains('reclaimSeat'));
      expect(find.text("You'll take over at the next hand"), findsOneWidget);

      h.fake.emit(
        h.fake.current.copyWith(
          room: () => playing(),
          hostChange: () => const HostChange(
            previousName: 'Priya',
            name: 'Rahul',
            reason: 'left',
            youAreHost: true,
          ),
        ),
      );
      await frames(tester, 2);
      expect(byKey('host-change'), findsOneWidget);
      expect(find.textContaining('You are now the host'), findsOneWidget);
    });

    String waitingText(WidgetTester tester) => tester
        .widget<Text>(
          find.descendant(
            of: byKey('poker-waiting'),
            matching: find.byType(Text),
          ),
        )
        .data!;

    for (final landscape in [false, true]) {
      testWidgets('my turn but not mine to play: the bar says why '
          '(${landscape ? 'landscape' : 'portrait'})', (tester) async {
        // My seat (0) is on turn, but a bot is playing it (away or
        // disconnected takeover).
        final s = facingCalls(6);
        expect(s.turn, 0);
        final takenOver = playing(
          seats: [
            pokerHuman(0, 'Rahul', botControlled: true),
            pokerHuman(1, 'Priya'),
            for (var i = 2; i < 6; i++) pokerBot(i),
          ],
        );
        final h = PokerHarness(
          initial: pokerInRoom(takenOver, poker: pokerMatchOf(s)),
        );
        await h.pump(
          tester,
          size: landscape ? const Size(844, 390) : const Size(390, 844),
        );
        routerOf(tester).go('/proom/555123/table');
        await frames(tester);
        expect(find.byType(PokerTableScreen), findsOneWidget);
        expect(byKey('poker-action-call'), findsNothing);
        expect(waitingText(tester), 'A bot is playing for you…');
        expect(find.text('Your turn'), findsNothing);
        // Alongside the banner with "I'm back".
        expect(byKey('takeover-banner'), findsOneWidget);
        expect(byKey('im-back'), findsOneWidget);

        // Back in my hands, but the connection dropped.
        h.fake.emit(
          h.fake.current.copyWith(
            room: () => playing(),
            connection: ConnectionStatus.reconnecting,
          ),
        );
        await frames(tester, 2);
        expect(waitingText(tester), 'Waiting to reconnect…');

        // Online, my move on its way.
        h.fake.emit(
          h.fake.current.copyWith(
            connection: ConnectionStatus.online,
            pending: () => PendingAction(
              actionId: 'a',
              expectedVersion: s.stateVersion,
              pokerMove: const CallMove(),
            ),
          ),
        );
        await frames(tester, 2);
        expect(waitingText(tester), 'Sending your move…');

        // Mine to play: the buttons are back.
        h.fake.emit(h.fake.current.copyWith(pending: () => null));
        await frames(tester, 2);
        expect(byKey('poker-waiting'), findsNothing);
        expect(byKey('poker-action-call'), findsOneWidget);
      });
    }

    testWidgets('the hand result shows "Ready 1/2"; Continue acks it', (
      tester,
    ) async {
      final s = stateWithFreshResult(6);
      final r = s.recentHandResults.single;
      final h = await openTable(
        tester,
        pokerInRoom(
          playing(),
          poker: pokerMatchOf(
            s,
            pauseUntil: now() + 6000,
            handAck: HandAckStatus(
              hand: r.handNumber,
              acked: [1],
              needed: [0, 1],
            ),
          ),
          results: [r],
        ),
      );
      expect(byKey('poker-result'), findsOneWidget);
      expect(find.text('Ready 1/2'), findsOneWidget);
      expect(byKey('poker-turn-ring'), findsNothing);
      await tester.tap(byKey('poker-result-continue'));
      await frames(tester, 2);
      expect(h.fake.calls, contains('continuePokerResult'));
      expect(byKey('poker-result'), findsNothing);
    });

    testWidgets('a result the pause has moved past is dropped on my turn', (
      tester,
    ) async {
      final r = stateWithFreshResult(6).recentHandResults.single;
      final h = await openTable(
        tester,
        pokerInRoom(
          playing(),
          poker: pokerMatchOf(facingCalls(6)),
          results: [r],
        ),
      );
      expect(h.fake.calls, contains('continuePokerResult'));
      expect(byKey('poker-result'), findsNothing);
      expect(byKey('poker-action-call'), findsOneWidget);
    });

    testWidgets('a busted player watches; Leave asks first', (tester) async {
      final s = playPokerUntil(newPokerMatch(6, seed: 4), (x) => x.busted[0]);
      expect(s.busted[0], isTrue);
      expect(s.phase, isNot(PokerPhase.matchEnd));
      final h = await openTable(
        tester,
        pokerInRoom(playing(), poker: pokerMatchOf(s)),
      );
      expect(byKey('poker-watching'), findsOneWidget);
      expect(byKey('poker-bust'), findsNothing);
      await tester.tap(byKey('poker-back'));
      await frames(tester, 3);
      expect(byKey('poker-leave-dialog'), findsOneWidget);
      expect(
        find.text('You will leave the room. The others play on.'),
        findsOneWidget,
      );
      await tester.tap(byKey('poker-leave-confirm'));
      await frames(tester, 4);
      expect(h.fake.calls, contains('leave'));
      expect(locationOf(tester), '/poker/friends');
    });

    testWidgets('match end: Play again votes and returns to the lobby', (
      tester,
    ) async {
      final end = playPokerUntil(newPokerMatch(3), (_) => false);
      final h = await openTable(
        tester,
        pokerInRoom(
          pokerRoom(
            matchNo: 1,
            seats: [
              pokerHuman(0, 'Rahul'),
              pokerHuman(1, 'Priya'),
              pokerBot(2),
            ],
          ),
          poker: pokerMatchOf(end),
        ),
      );
      expect(locationOf(tester), '/proom/555123/table');
      expect(
        find.byKey(const ValueKey('poker-match-end-title')),
        findsOneWidget,
      );
      await tester.tap(byKey('poker-play-again'));
      await frames(tester, 4);
      expect(h.fake.calls, contains('rematch'));
      expect(locationOf(tester), '/proom/555123');
      expect(find.byType(PokerLobbyScreen), findsOneWidget);
    });
  });
}
