// OnlineRoomController in a poker room, against the real game server in
// process (server/ package via dev_dependency, loopback port).
@Timeout(Duration(minutes: 3))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart' as srv;
import 'package:flutter_test/flutter_test.dart';
import 'package:poker_engine/poker_engine.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/online/room_socket.dart';

import 'support/local_server.dart';

/// Plays poker for [c] until [stop]: dismisses results, and on its turn
/// checks, calls (mostly), goes all-in now and then, else folds.
Future<int> autoplayPoker(
  TestClient c, {
  required bool Function(OnlineRoomState s) stop,
  Duration timeout = const Duration(seconds: 90),
}) async {
  final rng = Random(c.uid.hashCode);
  var sent = 0;
  final end = DateTime.now().add(timeout);
  while (!stop(c.state)) {
    if (DateTime.now().isAfter(end)) {
      throw TimeoutException(
        'poker autoplay timed out; v=${c.state.poker?.stateVersion}',
      );
    }
    final s = c.state;
    if (s.pokerResults.isNotEmpty) {
      c.ctrl.continuePokerResult();
      continue;
    }
    final l = s.pokerLegal;
    if (!l.isEmpty) {
      final roll = rng.nextInt(100);
      final PokerMove move = l.canAllIn && roll < 12
          ? const AllInMove()
          : l.canCheck
          ? const CheckMove()
          : l.canCall && roll < 80
          ? const CallMove()
          : const FoldMove();
      sent++;
      final err = await c.ctrl.playPoker(move);
      // A bot or timeout can win a race; anything else is a bug.
      if (err != null && err != friendlyError(ErrorCode.staleVersion)) {
        fail('playPoker($move) failed: $err');
      }
      continue;
    }
    final v = s.poker?.stateVersion;
    await c.until(
      (n) =>
          stop(n) ||
          !n.pokerLegal.isEmpty ||
          n.pokerResults.isNotEmpty ||
          n.poker?.stateVersion != v,
      timeout: end.difference(DateTime.now()) + const Duration(seconds: 1),
      what: 'my poker turn',
    );
  }
  return sent;
}

bool pokerOver(OnlineRoomState s) =>
    (s.poker?.matchOver ?? false) && s.room?.status == RoomStatus.lobby;

void main() {
  late LocalServer server;
  final clients = <TestClient>[];

  TestClient client(String uid, {String? name}) {
    final c = TestClient.create(server, uid: uid, name: name ?? 'Name $uid');
    clients.add(c);
    return c;
  }

  setUp(() async {
    server = await LocalServer.start();
  });

  tearDown(() async {
    for (final c in clients) {
      await c.dispose();
    }
    clients.clear();
    await server.stop();
  });

  /// Only own hole cards / own views ever reached [c].
  void expectPrivate(TestClient c, int seat) {
    var states = 0;
    for (final f in c.frames) {
      final j = jsonDecode(f) as Map<String, Object?>;
      expect(hasForbiddenKey(j), isFalse, reason: f);
      expect(f.contains('"holeCards"'), isFalse);
      expect(j['t'], isNot('state'), reason: 'no 29 state in a poker room');
      if (j['t'] == 'pokerState') {
        states++;
        expect((j['view'] as Map)['seat'], seat);
      }
    }
    expect(states, greaterThan(0));
    expect(server.auditor.violations, isEmpty);
    expect(server.auditor.pokerStatesChecked, greaterThan(0));
  }

  test('poker room: create, seat count, join, full match, results, '
      'rematch votes', () async {
    final host = client('ph1', name: 'Rahul');
    expect(await host.ctrl.connect(), isNull);
    expect(
      await host.ctrl.createPokerRoom(BotDifficulty.easy, seats: 8),
      isNull,
    );
    var s = host.state;
    expect(s.isPoker, isTrue);
    expect(s.room!.seatCount, 8);
    expect(s.names, hasLength(8));
    expect(s.connected, hasLength(8));
    expect(s.mySeat, 0);
    final code = s.room!.code;
    // Saved for "Rejoin room" at launch, with its game.
    expect(host.store.activeRoom?.roomCode, code);
    expect(host.store.activeRoom?.game, OnlineGame.poker);

    // The host shrinks the table before anyone joins.
    expect(await host.ctrl.setSeats(4), isNull);
    expect(host.state.room!.seatCount, 4);
    expect(host.state.names, hasLength(4));

    final guests = [client('pg1', name: 'Priya'), client('pg2', name: 'Ravi')];
    for (final g in guests) {
      expect(await g.ctrl.connect(), isNull);
      expect(await g.ctrl.joinRoom(code), isNull);
      expect(g.state.isPoker, isTrue);
      expect(await g.ctrl.setReady(true), isNull);
    }
    await host.until(
      (s) => s.room!.seats.where((x) => x.isHuman && x.ready).length == 3,
    );
    expect(await guests[0].ctrl.setSeats(6), friendlyError(ErrorCode.notHost));
    expect(await host.ctrl.start(), isNull);
    s = await host.until((s) => s.poker != null, what: 'first pokerState');
    expect(s.poker!.view.seat, 0);
    expect(s.poker!.view.seats, 4);
    expect(s.poker!.view.myHoleCards, hasLength(2));
    expect(s.room!.seats.where((x) => x.isBot), hasLength(1));

    final all = [host, ...guests];
    final results = <int>{};
    final sub = host.container.listen<OnlineRoomState>(onlineRoomProvider, (
      _,
      n,
    ) {
      final r = n.currentPokerResult;
      if (r != null) {
        results.add(r.handNumber);
        // My cards for that hand are known (shown, or remembered).
        if (n.pokerResultHoleCards.isNotEmpty) {
          expect(n.pokerResultHoleCards, hasLength(2));
        }
      }
    });
    await Future.wait([for (final c in all) autoplayPoker(c, stop: pokerOver)]);
    sub.close();
    expect(results, isNotEmpty);

    for (final (i, c) in all.indexed) {
      final st = await c.until(pokerOver, what: 'match over');
      expect(st.pokerLegal.isEmpty, isTrue);
      expectPrivate(c, i);
    }
    final winner = host.state.poker!.view.winner!;
    await host.until((s) => s.room!.seats[winner].wins == 1);
    // Rematch votes like 29: everyone reads not ready after the match.
    expect(host.state.awaitingRematchVote, isTrue);
    expect(await guests[0].ctrl.rematch(), isNull);
    await host.until((s) => s.rematchVotes.$1 == 1);
  });

  test('reconnect mid-hand resumes the poker table; a 29-only client '
      'cannot join', () async {
    final host = client('pr1', name: 'Asha');
    expect(await host.ctrl.connect(), isNull);
    expect(
      await host.ctrl.createPokerRoom(BotDifficulty.easy, seats: 3),
      isNull,
    );
    final code = host.state.room!.code;

    // An old client (no hello.games) is told to update.
    final oldSocket = RoomSocket(
      url: server.wsUri,
      tokens: DevTokenSource(() => 'old1'),
      appVersion: '1.0.0+1',
      displayName: () => 'Old',
    );
    final welcomed = oldSocket.messages.firstWhere((m) => m is WelcomeMsg);
    oldSocket.start();
    await welcomed;
    final answer = oldSocket.messages.firstWhere((m) => m is ErrorMsg);
    oldSocket.send(JoinRoomMsg(code: code));
    expect((await answer as ErrorMsg).code, ErrorCode.upgradeRequired);
    await oldSocket.dispose();

    expect(await host.ctrl.start(), isNull);
    await host.until((s) => s.poker != null);
    // Play a few hands, then drop the connection.
    await autoplayPoker(
      host,
      stop: (s) => (s.poker?.view.handNumber ?? 0) >= 3 || pokerOver(s),
    );
    final before = host.state.poker!.stateVersion;
    server.proxy.severAll();
    await host.until((s) => !s.online, what: 'offline');
    await host.until((s) => s.online, what: 'back online');
    final back = await host.until(
      (s) => s.poker != null && s.poker!.stateVersion >= before,
      what: 'resynced',
    );
    expect(back.isPoker, isTrue);
    expect(back.poker!.view.seat, 0);
    await autoplayPoker(host, stop: pokerOver);
    expectPrivate(host, 0);
    // The match log never applied an action twice.
    final roomId = host.state.room!.roomId;
    final log = await server.store.loadActions(roomId);
    final ids = [
      for (final a in log)
        if (a.source == 'human') a.actionId,
    ];
    expect(ids.toSet().length, ids.length);
    expect(server.registry.actors.single, isA<srv.PokerRoomActor>());
  });
}
