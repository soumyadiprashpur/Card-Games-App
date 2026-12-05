// Friends screens at phone sizes with real (Roboto) text widths: nothing
// overflows and the main buttons are on screen without scrolling. Also the
// rule that moves the room screens between the lobby and the table.
import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/online_store.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/online/room_socket.dart';
import 'package:twentynine/src/table/online_table_source.dart' show matchKey;
import 'package:twentynine/src/ui/friends/lobby_screen.dart';
import 'package:twentynine/src/ui/friends/room_guard.dart';

import '../real_fonts.dart';
import '../test_helpers.dart';
import '../ui_states.dart';
import 'friends_support.dart';

const sizes = [
  Size(360, 640),
  Size(360, 580), // what a 360x640 phone leaves the app
  Size(390, 844),
  Size(740, 336),
  Size(700, 284), // what a 740x336 phone leaves the app
];

final longNames = roomWith(
  seats: [
    human(0, 'Rahulkumar Sen'),
    human(1, 'Abcdefghijklmnop', ready: true),
    human(2, 'Priyanka Banerji', ready: true),
    human(3, 'Mmmmmmmmmmmmmmmm', connected: false),
  ],
  matchNo: 2,
  teamWins: [1, 1],
);

void expectOnScreen(WidgetTester tester, Finder f, String why) {
  expect(f.hitTestable(), findsWidgets, reason: why);
  final r = tester.getRect(f.first);
  final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
  expect(r.bottom, lessThanOrEqualTo(screen.height + 0.01), reason: why);
  expect(r.right, lessThanOrEqualTo(screen.width + 0.01), reason: why);
}

/// Texts under [within] that are cut short (ellipsis or lost lines).
List<String> cutTexts(WidgetTester tester, {required Finder within}) => [
  for (final e
      in find
          .descendant(of: within, matching: find.byType(RichText))
          .evaluate())
    if ((e.renderObject! as RenderParagraph).didExceedMaxLines)
      (e.widget as RichText).text.toPlainText(),
];

void main() {
  setUpAll(() async {
    expect(await loadRealFonts(), isTrue, reason: 'SDK Roboto fonts');
  });

  for (final size in sizes) {
    testWidgets('29 hub with a saved match and a saved room fits at $size', (
      tester,
    ) async {
      final h = FriendsHarness(
        initialMatch: saved(southAuction()),
        activeRoom: ActiveRoom(
          roomId: 'r',
          roomCode: '482913',
          serverUrl: 'ws://x/ws',
          joinedAt: DateTime(2026),
        ),
      );
      await h.pump(tester, size: size);
      await goTo(tester, '/29');
      for (final label in [
        'Continue match',
        'New match vs bots',
        'Play with friends',
        'Rejoin room 482 913',
        'Rules',
        'Stats',
        'Settings',
      ]) {
        expectOnScreen(tester, find.text(label), '$label at $size');
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('hub fits at $size (notice + join error)', (tester) async {
      final h = FriendsHarness(displayName: 'Abcdefghijklmnop');
      h.fake.results['joinRoom'] = friendlyError(
        ErrorCode.roomNotFound,
        roomCode: '482913',
      );
      await h.pump(tester, size: size);
      await goTo(tester, '/friends');
      for (final label in ['Create a room', 'Join', 'Edit']) {
        expectOnScreen(tester, find.text(label), '$label at $size');
      }
      expectOnScreen(
        tester,
        find.byKey(const ValueKey('code-field')),
        'code at $size',
      );
      await tester.enterText(
        find.byKey(const ValueKey('code-field')),
        '482913',
      );
      await tester.pumpAndSettle();
      expect(
        find.text('No room with code 482913. Check the code.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('name and create sheets fit at $size', (tester) async {
      final h = FriendsHarness();
      await h.pump(tester, size: size);
      await goTo(tester, '/friends');
      await tester.tap(find.text('Create a room'));
      await tester.pumpAndSettle();
      expectOnScreen(tester, find.text('Create room'), 'create at $size');
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Create room'));
      await tester.pumpAndSettle();

      await goTo(tester, '/friends');
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Save'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('host lobby with long names fits at $size', (tester) async {
      final h = FriendsHarness(initial: inRoom(longNames));
      await h.pump(tester, size: size);
      await goTo(tester, '/room/482913');
      for (var seat = 0; seat < 4; seat++) {
        expectOnScreen(
          tester,
          find.byKey(ValueKey('seat-$seat')),
          'seat $seat at $size',
        );
      }
      for (final label in ['Start rematch', 'Leave room', 'Easy', 'Hard']) {
        expectOnScreen(tester, find.text(label), '$label at $size');
      }
      expect(find.text('Reconnecting'), findsOneWidget);
      // No seat text is cut ("Reconnecting · Not re…" was): the status
      // wraps; names too in portrait.
      final cut = cutTexts(
        tester,
        within: find.byWidgetPredicate((w) => w is LobbySeatPlate),
      );
      expect(cut.where((t) => t.contains('·')), isEmpty, reason: '$size');

      // Offline and ready: still just "Reconnecting".
      final seats = [...longNames.seats]
        ..[3] = human(3, 'Mmmmmmmmmmmmmmmm', connected: false, ready: true);
      h.fake.emit(
        inRoom(roomWith(seats: seats, matchNo: 2, teamWins: const [1, 1])),
      );
      await tester.pump();
      expect(find.text('Reconnecting'), findsOneWidget);
      expect(
        cutTexts(
          tester,
          within: find.byWidgetPredicate((w) => w is LobbySeatPlate),
        ).where((t) => t.contains('Reconnecting')),
        isEmpty,
        reason: '$size',
      );
      for (final label in ['Start rematch', 'Leave room']) {
        expectOnScreen(tester, find.text(label), '$label at $size');
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('guest lobby and rejoining fit at $size', (tester) async {
      final guest = roomWith(
        you: 1,
        seats: [
          human(0, 'Priyanka Banerji'),
          human(1, 'Rahul'),
          emptySeat(2),
          botSeat(3),
        ],
      );
      final h = FriendsHarness(initial: inRoom(guest));
      await h.pump(tester, size: size);
      await goTo(tester, '/room/482913');
      for (final label in ["I'm ready", 'Leave room']) {
        expectOnScreen(tester, find.text(label), '$label at $size');
      }
      expect(tester.takeException(), isNull);

      h.fake.emit(
        const OnlineRoomState(
          connection: ConnectionStatus.reconnecting,
          resuming: true,
        ),
      );
      await tester.pump();
      expectOnScreen(
        tester,
        find.text('Rejoining room 482 913…'),
        'rejoining at $size',
      );
      expect(find.text('Cancel'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  group('roomRouteFor', () {
    MatchState finished() {
      var s = Engine.newMatch(matchSeed: 29, firstDealer: Seats.west);
      for (var i = 0; i < 20000 && s.phase != Phase.matchEnd; i++) {
        s = step(s);
      }
      return s;
    }

    OnlineMatch matchOf(MatchState s) => OnlineMatch(
      roomId: 'r_test',
      matchNo: 1,
      stateVersion: 99,
      view: Engine.viewFor(s, 0),
      legal: const [],
      turnSeat: null,
      turnDeadline: null,
      pauseUntil: null,
      serverNow: 0,
      canSkip: false,
      skip: null,
      seats: const [],
      events: const [],
      previousView: null,
    );

    final playing = roomWith(status: RoomStatus.playing);
    final lobbyNotReady = roomWith(matchNo: 1);
    final lobbyReady = roomWith(
      seats: [
        human(0, 'Rahul', ready: true),
        emptySeat(1),
        emptySeat(2),
        emptySeat(3),
      ],
      matchNo: 1,
    );

    test('the lobby follows the match start', () {
      expect(
        roomRouteFor(inRoom(playing), onTable: false),
        '/room/482913/table',
      );
      expect(roomRouteFor(inRoom(playing), onTable: true), isNull);
      expect(roomRouteFor(inRoom(lobbyNotReady), onTable: false), isNull);
      expect(roomRouteFor(const OnlineRoomState(), onTable: true), isNull);
    });

    test('the table keeps the match result until a rematch vote', () {
      final over = matchOf(finished());
      expect(over.matchOver, isTrue);
      OnlineRoomState with_(RoomSnapshot r, OnlineMatch? m) =>
          inRoom(r).copyWith(match: () => m);
      final key = matchKey(over);
      expect(key, 'r_test:1');
      // The server resets every `ready` at match end: not ready means my
      // rematch vote is still to come (awaitingRematchVote), so the result
      // stays. My vote (ready) or the local done flag moves to the lobby.
      expect(roomRouteFor(with_(lobbyNotReady, over), onTable: true), isNull);
      expect(
        roomRouteFor(
          with_(lobbyNotReady, over),
          onTable: true,
          resultDone: 'r_test:0',
        ),
        isNull,
      );
      expect(with_(lobbyReady, over).awaitingRematchVote, isFalse);
      expect(
        roomRouteFor(with_(lobbyReady, over), onTable: true),
        '/room/482913',
      );
      for (final room in [lobbyNotReady, lobbyReady]) {
        expect(
          roomRouteFor(with_(room, over), onTable: true, resultDone: key),
          '/room/482913',
        );
        // Already in the lobby: stay there.
        expect(
          roomRouteFor(with_(room, over), onTable: false, resultDone: key),
          isNull,
        );
      }
      expect(
        roomRouteFor(with_(lobbyNotReady, null), onTable: true),
        '/room/482913',
      );
      // A lobby snapshot racing ahead of the final state: stay.
      final midMatch = matchOf(Engine.newMatch(matchSeed: 1, firstDealer: 0));
      expect(
        roomRouteFor(
          with_(lobbyReady, midMatch),
          onTable: true,
          resultDone: key,
        ),
        isNull,
      );
    });
  });
}
