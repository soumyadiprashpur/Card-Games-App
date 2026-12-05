// Friends hub, name prompt, create / join, lobby host controls, invite,
// navigation and exits, driven by a fake OnlineRoomController.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/online_store.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/online/room_socket.dart';
import 'package:twentynine/src/ui/friends/friends_providers.dart';
import 'package:twentynine/src/ui/friends/lobby_screen.dart';
import 'package:twentynine/src/ui/table_screen.dart';

import '../test_helpers.dart' show open29Hub;
import 'friends_support.dart';

void main() {
  group('room code and invite text', () {
    test('codes are grouped 3 + 3 and read digit by digit', () {
      expect(formatRoomCode('482913'), '482 913');
      expect(formatRoomCode('482 913'), '482 913');
      expect(formatRoomCode('12'), '12');
      expect(spokenRoomCode('482913'), '4 8 2, 9 1 3');
    });

    test('the invite has the grouped code; a link only with a domain', () {
      final text = inviteText('482913');
      expect(text, contains('Room code: 482 913'));
      expect(text, contains('Play with friends'));
      expect(text, isNot(contains('http')));
      final linked = inviteText('482913', linkBase: 'https://example.org/r');
      expect(linked, contains('Tap to join: https://example.org/r/482913'));
      expect(linked, contains('Room code: 482 913'));
    });

    test('seats are placed from my point of view', () {
      expect(spotOf(2, 2), SeatSpot.bottom);
      expect(spotOf(3, 2), SeatSpot.right);
      expect(spotOf(0, 2), SeatSpot.top);
      expect(spotOf(1, 2), SeatSpot.left);
    });
  });

  group('Home', () {
    testWidgets('first "Play with friends" asks for a name, validated', (
      tester,
    ) async {
      final h = FriendsHarness(displayName: null);
      await h.pump(tester);
      expect(find.text('Rejoin room 482 913'), findsNothing);
      await open29Hub(tester);
      expect(find.text('Rejoin room 482 913'), findsNothing);
      await tester.tap(find.text('Play with friends'));
      await tester.pumpAndSettle();
      expect(find.text('What should friends call you?'), findsOneWidget);
      // The suggested default is filled in.
      expect(find.textContaining('Player '), findsWidgets);

      await tester.enterText(find.byKey(const ValueKey('name-field')), 'R');
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Use at least 2 characters.'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('name-field')), 'R@hul');
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(
        find.text('Use letters, numbers and spaces only.'),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const ValueKey('name-field')),
        '  Rahul  ',
      );
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(locationOf(tester), '/friends');
      expect(find.text('Playing as Rahul'), findsOneWidget);
      expect(h.store.identity!.displayName, 'Rahul');
      expect(h.fake.calls, contains('connect'));
      expect(find.text('Online'), findsOneWidget);
    });

    testWidgets('dismissing the name prompt stays on the 29 hub', (
      tester,
    ) async {
      final h = FriendsHarness(displayName: null);
      await h.pump(tester);
      await open29Hub(tester);
      await tester.tap(find.text('Play with friends'));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(20, 20)); // outside the sheet
      await tester.pumpAndSettle();
      expect(locationOf(tester), '/29');
      expect(find.text('New match vs bots'), findsOneWidget);
      expect(h.store.identity!.displayName, isNull);
    });

    testWidgets('a saved room shows "Rejoin room" and opens its lobby', (
      tester,
    ) async {
      final room = roomWith();
      final h = FriendsHarness(
        activeRoom: ActiveRoom(
          roomId: 'r_test',
          roomCode: '482913',
          seat: 0,
          serverUrl: 'ws://10.0.2.2:8080/ws',
          joinedAt: DateTime(2026),
        ),
      );
      h.fake.roomOnSuccess = room;
      await h.pump(tester);
      // Home (the picker) shows it above the game tiles.
      expect(find.byKey(const ValueKey('game-29')), findsOneWidget);
      expect(find.text('Rejoin room 482 913'), findsOneWidget);
      // The 29 hub too, with its offline buttons unchanged.
      await open29Hub(tester);
      expect(find.text('New match vs bots'), findsOneWidget);
      expect(find.text('Rejoin room 482 913'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hub-back')));
      await tester.pumpAndSettle();
      expect(locationOf(tester), '/');
      await tester.tap(find.text('Rejoin room 482 913'));
      await tester.pump();
      await tester.pump();
      expect(locationOf(tester), '/room/482913');
      // Rejoining until the room arrives.
      expect(find.text('Rejoining room 482 913…'), findsOneWidget);
      expect(h.fake.calls, contains('connect'));
      h.fake.emit(inRoom(room));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('seat-0')), findsOneWidget);
      expect(find.text('Waiting for players… 1 of 4'), findsOneWidget);
    });
  });

  group('hub', () {
    testWidgets('the name can be edited later', (tester) async {
      final h = FriendsHarness();
      await h.pump(tester);
      await goTo(tester, '/friends');
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Your name'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('name-field')), 'Priya');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Playing as Priya'), findsOneWidget);
      expect(h.store.identity!.displayName, 'Priya');
      // Reconnects so the server learns the new name.
      expect(h.fake.calls, containsAllInOrder(['disconnect', 'connect']));
    });

    testWidgets('Create: choose Hard bots, then the lobby opens', (
      tester,
    ) async {
      final h = FriendsHarness();
      h.fake.roomOnSuccess = roomWith(bots: BotDifficulty.hard);
      await h.pump(tester);
      await goTo(tester, '/friends');
      await tester.tap(find.text('Create a room'));
      await tester.pumpAndSettle();
      expect(find.text('Bots for empty seats'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bots-hard')));
      await tester.pump();
      await tester.tap(find.text('Create room'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('createRoom(hard)'));
      expect(locationOf(tester), '/room/482913');
      expect(find.text('Room 482 913'), findsOneWidget);
      expect(find.text('Bot (Hard) if empty'), findsNWidgets(3));
    });

    testWidgets('Join: a pasted "482 913" submits by itself', (tester) async {
      final h = FriendsHarness();
      h.fake.roomOnSuccess = roomWith(
        you: 2,
        seats: [
          human(0, 'Amit'),
          emptySeat(1),
          human(2, 'Rahul'),
          emptySeat(3),
        ],
      );
      await h.pump(tester);
      await goTo(tester, '/friends');
      await tester.enterText(
        find.byKey(const ValueKey('code-field')),
        '482 913',
      );
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('joinRoom(482913)'));
      expect(locationOf(tester), '/room/482913');
      expect(find.text("Tap I'm ready when you're set."), findsOneWidget);
    });

    testWidgets('Join errors show under the boxes; the code stays', (
      tester,
    ) async {
      final h = FriendsHarness();
      h.fake.results['joinRoom'] = friendlyError(
        ErrorCode.roomNotFound,
        roomCode: '111222',
      );
      await h.pump(tester);
      await goTo(tester, '/friends');
      await tester.enterText(
        find.byKey(const ValueKey('code-field')),
        '111222',
      );
      await tester.pumpAndSettle();
      expect(
        find.text('No room with code 111222. Check the code.'),
        findsOneWidget,
      );
      expect(locationOf(tester), '/friends');
      expect(find.text('1'), findsWidgets); // the boxes keep the digits

      h.fake.results['joinRoom'] = friendlyError(ErrorCode.roomFull);
      await tester.tap(find.text('Join'));
      await tester.pumpAndSettle();
      expect(find.text('This room is full.'), findsOneWidget);
      expect(
        find.text('No room with code 111222. Check the code.'),
        findsNothing,
      );

      // A short code is caught before sending.
      await tester.enterText(find.byKey(const ValueKey('code-field')), '12');
      await tester.tap(find.text('Join'));
      await tester.pumpAndSettle();
      expect(find.text('Enter the 6-digit room code.'), findsOneWidget);
    });

    testWidgets('server unreachable: message and Retry', (tester) async {
      final h = FriendsHarness();
      h.fake.connectTo = ConnectionStatus.reconnecting;
      await h.pump(tester);
      await goTo(tester, '/friends');
      expect(
        find.text("Can't reach the game server. Check your internet."),
        findsOneWidget,
      );
      await tester.tap(find.text('Retry'));
      expect(h.fake.calls, contains('reconnectNow'));
    });

    testWidgets('upgrade required blocks Create and Join', (tester) async {
      final h = FriendsHarness();
      h.fake.connectTo = ConnectionStatus.upgradeRequired;
      await h.pump(tester);
      await goTo(tester, '/friends');
      expect(find.text('Update the app to play online.'), findsOneWidget);
      expect(isEnabled(tester, buttonWith('Create a room')), isFalse);
      expect(isEnabled(tester, buttonWith('Join')), isFalse);
    });

    testWidgets('back to the 29 hub closes the idle connection', (
      tester,
    ) async {
      final h = FriendsHarness();
      await h.pump(tester);
      await goTo(tester, '/friends');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(locationOf(tester), '/29');
      expect(h.fake.calls, contains('disconnect'));
    });
  });

  group('lobby', () {
    RoomSnapshot hostRoom({bool priyaReady = false}) => roomWith(
      seats: [
        human(0, 'Rahul'),
        emptySeat(1),
        human(2, 'Priya', ready: priyaReady),
        emptySeat(3),
      ],
    );

    Future<FriendsHarness> openLobby(
      WidgetTester tester,
      RoomSnapshot room, {
      Size size = const Size(390, 844),
    }) async {
      final h = FriendsHarness(initial: inRoom(room));
      await h.pump(tester, size: size);
      await goTo(tester, '/room/${room.code}');
      return h;
    }

    testWidgets('seats, teams, host badge and status are all text', (
      tester,
    ) async {
      await openLobby(tester, hostRoom());
      expect(find.text('You'), findsOneWidget);
      expect(find.text('Priya'), findsOneWidget);
      expect(find.text('Partner'), findsOneWidget);
      expect(find.text('Opponent'), findsNWidgets(2));
      expect(find.text('Host'), findsOneWidget);
      expect(find.text('Not ready'), findsOneWidget);
      expect(find.byIcon(Icons.star), findsOneWidget);
      expect(find.text('Waiting for players… 2 of 4'), findsOneWidget);
      expect(find.text('Waiting for Priya to be ready.'), findsOneWidget);
      // Seats read as one sentence.
      expect(
        find.bySemanticsLabel(
          RegExp(r'^Seat across, Priya, Partner, connected, Not ready$'),
        ),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel(RegExp(r'^Your seat, you, Your team, host')),
        findsOneWidget,
      );
    });

    testWidgets('Start waits for everyone to be ready, then confirms bots', (
      tester,
    ) async {
      final h = await openLobby(tester, hostRoom());
      expect(isEnabled(tester, buttonWith('Start match')), isFalse);
      h.fake.emit(inRoom(hostRoom(priyaReady: true)));
      await tester.pump();
      expect(isEnabled(tester, buttonWith('Start match')), isTrue);
      await tester.tap(find.text('Start match'));
      await tester.pumpAndSettle();
      expect(find.text('Start with 2 bots?'), findsOneWidget);
      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('start'));
    });

    testWidgets('a start error is shown in the lobby', (tester) async {
      final h = await openLobby(tester, hostRoom(priyaReady: true));
      h.fake.results['start'] = friendlyError(ErrorCode.notReady);
      await tester.tap(find.text('Start match'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start'));
      await tester.pumpAndSettle();
      expect(
        find.text('Everyone must be ready and connected to start.'),
        findsOneWidget,
      );
    });

    testWidgets('host: kick with a confirm, swap seats, bot difficulty', (
      tester,
    ) async {
      final h = await openLobby(tester, hostRoom());
      await tester.tap(find.byKey(const ValueKey('seat-2')));
      await tester.pumpAndSettle();
      expect(find.text('Move here'), findsOneWidget);
      expect(find.text('Swap with…'), findsOneWidget);
      await tester.tap(find.text('Remove from room'));
      await tester.pumpAndSettle();
      expect(find.text('Remove Priya?'), findsOneWidget);
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('kick(2)'));

      await tester.tap(find.byKey(const ValueKey('seat-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Swap with…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open seat (right seat)'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('swap(2,1)'));

      await tester.tap(find.byKey(const ValueKey('seat-3')));
      await tester.pumpAndSettle();
      expect(find.text('Remove from room'), findsNothing);
      await tester.tap(find.text('Move here'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('swap(0,3)'));

      await tester.tap(find.text('Hard'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('setBots(hard)'));
    });

    testWidgets('guest: Ready toggle, sit in an empty seat, no Start', (
      tester,
    ) async {
      final room = roomWith(
        you: 2,
        seats: [
          human(0, 'Amit'),
          emptySeat(1),
          human(2, 'Rahul'),
          emptySeat(3),
        ],
      );
      final h = await openLobby(tester, room);
      expect(find.text('Start match'), findsNothing);
      // Not ready yet: prompted to tap Ready (not "Waiting for Amit").
      expect(find.text("Tap I'm ready when you're set."), findsOneWidget);
      expect(find.text('Waiting for Amit to start.'), findsNothing);
      await tester.tap(find.text("I'm ready"));
      await tester.pump();
      expect(h.fake.calls, contains('setReady(true)'));

      // Amit (host) sits across; his seat offers nothing to a guest.
      expect(find.text('Amit'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('seat-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sit here'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('sit(1)'));

      // Marked ready: the button says so (not only by colour).
      final seats = [...room.seats]..[2] = human(2, 'Rahul', ready: true);
      h.fake.emit(inRoom(roomWith(you: 2, seats: seats)));
      await tester.pump();
      expect(find.text("Ready (tap if you're not)"), findsOneWidget);
      expect(find.text('Waiting for Amit to start.'), findsOneWidget);
      expect(find.text("Tap I'm ready when you're set."), findsNothing);
    });

    testWidgets('guest after a match: prompted to tap Ready for a rematch', (
      tester,
    ) async {
      final room = roomWith(
        you: 2,
        matchNo: 1,
        seats: [human(0, 'Hema'), botSeat(1), human(2, 'Rahul'), botSeat(3)],
      );
      await openLobby(tester, room);
      expect(
        find.text("Tap Ready for a rematch when you're set."),
        findsOneWidget,
      );
    });

    testWidgets('an offline friend: Start offers a bot in their seat', (
      tester,
    ) async {
      final room = roomWith(
        matchNo: 1,
        seats: [
          human(0, 'Hema'),
          botSeat(1),
          human(2, 'Ravi', connected: false),
          botSeat(3),
        ],
      );
      final h = await openLobby(tester, room);
      expect(find.text('Reconnecting'), findsOneWidget);
      expect(
        find.text('Ravi is offline. You can start with a bot in their seat.'),
        findsOneWidget,
      );
      expect(isEnabled(tester, buttonWith('Start rematch')), isTrue);
      await tester.tap(find.text('Start rematch'));
      await tester.pumpAndSettle();
      expect(find.text('Ravi is offline'), findsOneWidget);
      expect(
        find.text(
          'Start with a bot in their seat? They take it back when they '
          'reconnect.',
        ),
        findsOneWidget,
      );
      // Wait: nothing sent.
      await tester.tap(find.text('Wait'));
      await tester.pumpAndSettle();
      expect(h.fake.calls.where((c) => c.startsWith('start')), isEmpty);
      await tester.tap(find.text('Start rematch'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start with a bot'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('start(botForAbsent)'));
    });

    testWidgets('an offline friend does not excuse a present one who is not '
        'ready', (tester) async {
      final room = roomWith(
        seats: [
          human(0, 'Hema'),
          human(1, 'Asha'),
          human(2, 'Ravi', connected: false),
          human(3, 'Mitra', ready: true),
        ],
      );
      final h = await openLobby(tester, room);
      expect(find.text('Waiting for Asha to be ready.'), findsOneWidget);
      expect(isEnabled(tester, buttonWith('Start match')), isFalse);
      final seats = [...room.seats]..[1] = human(1, 'Asha', ready: true);
      h.fake.emit(inRoom(roomWith(seats: seats)));
      await tester.pump();
      expect(isEnabled(tester, buttonWith('Start match')), isTrue);
      await tester.tap(find.text('Start match'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('absent-start')), findsOneWidget);
    });

    test('absent texts', () {
      expect(absentTitle(['Ravi', 'Hema']), 'Ravi and Hema are offline');
      expect(
        absentQuestion(['Ravi'], 1),
        'Start with a bot in their seat? They take it back when they '
        'reconnect. Empty seats will be bots too.',
      );
      expect(
        absentNote(['Ravi', 'Hema']),
        'Ravi and Hema are offline. You can start with a bot in their seats.',
      );
    });

    testWidgets('invite: Share sends the code text; Copy copies it', (
      tester,
    ) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied.add((call.arguments as Map)['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final h = await openLobby(tester, hostRoom());
      await tester.tap(find.byKey(const ValueKey('share-invite')));
      await tester.pump();
      expect(h.share.shared, hasLength(1));
      expect(h.share.shared.single.$1, contains('Room code: 482 913'));
      expect(h.share.shared.single.$2, 'Join my 29 game');

      await tester.tap(find.byKey(const ValueKey('copy-code')));
      await tester.pump();
      expect(copied, ['482913']);
      expect(find.text('Code copied'), findsOneWidget);

      // An empty seat offers "Invite a friend" too.
      await tester.tap(find.byKey(const ValueKey('seat-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Invite a friend'));
      await tester.pumpAndSettle();
      expect(h.share.shared, hasLength(2));
    });

    testWidgets('Leave asks first, then goes to the hub', (tester) async {
      final h = await openLobby(tester, hostRoom());
      await tester.tap(find.text('Leave room'));
      await tester.pumpAndSettle();
      expect(find.text('Leave room?'), findsOneWidget);
      await tester.tap(find.text('Stay'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, isNot(contains('leave')));

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Leave'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('leave'));
      expect(locationOf(tester), '/friends');
      expect(find.byKey(const ValueKey('notice-banner')), findsNothing);
    });

    testWidgets('the match start opens the table route', (tester) async {
      final h = await openLobby(tester, hostRoom(priyaReady: true));
      h.fake.emit(
        inRoom(roomWith(seats: hostRoom().seats, status: RoomStatus.playing)),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(locationOf(tester), '/room/482913/table');
      expect(find.byType(TableScreen), findsOneWidget);
    });

    for (final (kind, message) in [
      (RoomExitKind.kicked, 'The host removed you from the room.'),
      (RoomExitKind.closed, 'This room has closed (inactive).'),
      (RoomExitKind.replaced, 'You opened this game on another device.'),
      (RoomExitKind.upgradeRequired, 'Update the app to play online.'),
    ]) {
      testWidgets('exit "${kind.name}" goes to the hub with its message', (
        tester,
      ) async {
        final h = await openLobby(tester, hostRoom());
        h.fake.emit(
          const OnlineRoomState(connection: ConnectionStatus.online)
              .copyWith(exit: () => RoomExit(kind, message)),
        );
        await tester.pumpAndSettle();
        expect(locationOf(tester), '/friends');
        expect(find.text(message), findsWidgets);
        expect(find.byKey(const ValueKey('notice-banner')), findsOneWidget);
        expect(h.fake.calls, contains('clearExit'));
        // Nothing left to rejoin.
        await tester.tap(find.byTooltip('Dismiss'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('notice-banner')), findsNothing);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.textContaining('Rejoin room'), findsNothing);
      });
    }

    testWidgets('after the match: Home offers to rejoin while in the room', (
      tester,
    ) async {
      // Entering a room makes it the one Home offers.
      final h = await openLobby(tester, hostRoom());
      expect(h.fake.current.inRoom, isTrue);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(LobbyScreen)),
      );
      expect(container.read(rejoinCodeProvider), '482913');
    });
  });
}
