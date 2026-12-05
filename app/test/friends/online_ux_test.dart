// Online UX fixes from the emulator run (docs/audit/online-e2e.md): the
// match result stays until the player is done with it, relaunching with an
// active room opens Home (Rejoin), and the name counter reads what it shows.
import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/online_store.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/ui/friends/lobby_screen.dart';
import 'package:twentynine/src/ui/result_panels.dart';

import '../test_helpers.dart';
import 'friends_support.dart';

MatchState _finished() {
  var s = Engine.newMatch(matchSeed: 29, firstDealer: Seats.west);
  for (var i = 0; i < 20000 && s.phase != Phase.matchEnd; i++) {
    s = step(s);
  }
  return s;
}

OnlineMatch _matchOf(MatchState s, int seat) => OnlineMatch(
  roomId: 'r_test',
  matchNo: 1,
  stateVersion: s.stateVersion,
  view: Engine.viewFor(s, seat),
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

/// The room right after the match: lobby status, with every human
/// [ready] (their rematch votes are in) or not (the server resets them at
/// match end).
RoomSnapshot _afterMatch({required bool ready, int you = 0}) => roomWith(
  you: you,
  seats: [
    human(0, 'Rahul', ready: ready),
    human(1, 'Priya', ready: ready),
    botSeat(2),
    botSeat(3),
  ],
  matchNo: 1,
);

final _activeRoom = ActiveRoom(
  roomId: 'r_test',
  roomCode: '482913',
  seat: 0,
  serverUrl: 'ws://10.0.2.2:8080/ws',
  joinedAt: DateTime(2026),
);

void main() {
  final finished = _finished();

  group('match result online', () {
    Future<FriendsHarness> openResult(
      WidgetTester tester, {
      required bool ready,
      int you = 0,
    }) async {
      final playing = roomWith(
        you: you,
        seats: _afterMatch(ready: true, you: you).seats,
        status: RoomStatus.playing,
        matchNo: 1,
      );
      final h = FriendsHarness(initial: inRoom(playing));
      await h.pump(tester);
      await goTo(tester, '/room/482913/table');
      // The match ends: final state, then the room goes back to the lobby.
      h.fake.emit(
        inRoom(playing).copyWith(match: () => _matchOf(finished, you)),
      );
      await tester.pump();
      h.fake.emit(
        inRoom(_afterMatch(ready: ready, you: you))
            .copyWith(match: () => _matchOf(finished, you)),
      );
      await tester.pumpAndSettle();
      // The final hand's result comes first; Continue shows the match result.
      if (find.byType(HandResultPanel).evaluate().isNotEmpty) {
        expect(find.textContaining('· final hand'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('hand-continue')));
        await tester.pumpAndSettle();
      }
      return h;
    }

    testWidgets('my rematch vote already in: straight to the lobby', (
      tester,
    ) async {
      await openResult(tester, ready: true);
      expect(locationOf(tester), '/room/482913');
      expect(find.byType(LobbyScreen), findsOneWidget);
    });

    testWidgets('shows until Rematch (no votes yet)', (tester) async {
      final h = await openResult(tester, ready: false);
      expect(locationOf(tester), '/room/482913/table');
      expect(find.byType(MatchResultPanel), findsOneWidget);
      expect(find.text('Rematch'), findsOneWidget);
      // Still there a while later (a room update, a pong).
      h.fake.emit(h.fake.current.copyWith(rtt: Duration.zero));
      await tester.pumpAndSettle();
      expect(find.byType(MatchResultPanel), findsOneWidget);

      await tester.tap(find.text('Rematch'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, contains('rematch'));
      expect(locationOf(tester), '/room/482913');
      expect(find.byType(LobbyScreen), findsOneWidget);
    });

    testWidgets("a partner's vote shows Rematch 1/2", (tester) async {
      final h = await openResult(tester, ready: false);
      h.fake.emit(
        inRoom(
          roomWith(
            seats: [
              human(0, 'Rahul'),
              human(1, 'Priya', ready: true),
              botSeat(2),
              botSeat(3),
            ],
            matchNo: 1,
          ),
        ).copyWith(match: () => _matchOf(finished, 0)),
      );
      await tester.pumpAndSettle();
      expect(locationOf(tester), '/room/482913/table');
      expect(find.text('Rematch 1/2'), findsOneWidget);
      expect(isEnabled(tester, buttonWith('Rematch 1/2')), isTrue);
    });

    testWidgets('my vote seen by the server moves to the lobby', (
      tester,
    ) async {
      final h = await openResult(tester, ready: false);
      // No local done flag: only the room update (my seat ready).
      h.fake.emit(
        inRoom(_afterMatch(ready: true))
            .copyWith(match: () => _matchOf(finished, 0)),
      );
      await tester.pumpAndSettle();
      expect(locationOf(tester), '/room/482913');
    });

    testWidgets('the host can go back to the lobby without voting', (
      tester,
    ) async {
      final h = await openResult(tester, ready: false);
      expect(find.text('Back to lobby'), findsOneWidget);
      await tester.tap(find.text('Back to lobby'));
      await tester.pumpAndSettle();
      expect(h.fake.calls, isNot(contains('rematch')));
      expect(locationOf(tester), '/room/482913');
    });

    testWidgets('a guest has Rematch and Leave only', (tester) async {
      await openResult(tester, ready: false, you: 1);
      expect(find.byType(MatchResultPanel), findsOneWidget);
      expect(find.text('Back to lobby'), findsNothing);
      expect(find.text('Leave'), findsOneWidget);
    });

    testWidgets('the rematch starting opens the table again', (tester) async {
      final h = await openResult(tester, ready: false);
      await tester.tap(find.text('Rematch'));
      await tester.pumpAndSettle();
      expect(locationOf(tester), '/room/482913');
      final next = Engine.newMatch(matchSeed: 5, firstDealer: Seats.west);
      h.fake.emit(
        inRoom(
          roomWith(
            seats: _afterMatch(ready: true).seats,
            status: RoomStatus.playing,
            matchNo: 2,
          ),
        ).copyWith(
          match: () => OnlineMatch(
            roomId: 'r_test',
            matchNo: 2,
            stateVersion: next.stateVersion,
            view: Engine.viewFor(next, 0),
            legal: const [],
            turnSeat: next.turn,
            turnDeadline: null,
            pauseUntil: null,
            serverNow: 0,
            canSkip: false,
            skip: null,
            seats: const [],
            events: const [],
            previousView: null,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(locationOf(tester), '/room/482913/table');
      expect(find.byType(MatchResultPanel), findsNothing);
    });
  });

  group('relaunch', () {
    final midMatch = Engine.newMatch(matchSeed: 4, firstDealer: Seats.west);

    testWidgets('an active online room opens Home, Rejoin first', (
      tester,
    ) async {
      final h = FriendsHarness(
        activeRoom: _activeRoom,
        initialMatch: saved(midMatch),
      );
      await h.pump(tester);
      expect(locationOf(tester), '/');
      final rejoin = find.byKey(const ValueKey('rejoin-room'));
      final cont = find.text('Continue match');
      expect(rejoin, findsOneWidget);
      expect(cont, findsOneWidget);
      expect(
        tester.getTopLeft(rejoin).dy,
        lessThan(tester.getTopLeft(cont).dy),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('no online room: the offline match opens as before', (
      tester,
    ) async {
      final h = FriendsHarness(initialMatch: saved(midMatch));
      await h.pump(tester);
      expect(locationOf(tester), '/table');
    });
  });

  testWidgets('the name counter reads what it shows', (tester) async {
    final h = FriendsHarness(displayName: null);
    await h.pump(tester);
    final semantics = tester.ensureSemantics();
    await open29Hub(tester);
    await tester.tap(find.byKey(const ValueKey('play-with-friends')));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('name-field'));
    await tester.enterText(field, 'Tester');
    await tester.pump();
    expect(find.text('6/16'), findsOneWidget);
    expect(find.bySemanticsLabel('10 characters remaining'), findsOneWidget);
    await tester.enterText(field, 'Soumyadip Mand');
    await tester.pump();
    expect(find.text('14/16'), findsOneWidget);
    expect(find.bySemanticsLabel('2 characters remaining'), findsOneWidget);
    expect(find.bySemanticsLabel('10 characters remaining'), findsNothing);
    semantics.dispose();
  });
}
