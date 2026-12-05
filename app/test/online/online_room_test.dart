// OnlineRoomController + RoomSocket against the real game server running in
// process (server/ package via dev_dependency, dev auth, loopback port).
//
// Full matches over real sockets: allow for a loaded machine (the default
// 30 s per test is too tight when the whole suite runs in parallel).
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:cardgame_server/cardgame_server.dart' as srv;
import 'package:flutter_test/flutter_test.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/online_store.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/online/room_socket.dart';

import 'support/local_server.dart';

void main() {
  late LocalServer server;
  final clients = <TestClient>[];

  TestClient client(String uid, {String? name, MemoryOnlineStore? store}) {
    final c = TestClient.create(
      server,
      uid: uid,
      name: name ?? 'Name $uid',
      store: store,
    );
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

  /// Creates a room as [host] and returns its code.
  Future<String> createRoom(TestClient host) async {
    expect(await host.ctrl.connect(), isNull);
    expect(await host.ctrl.createRoom(BotDifficulty.easy), isNull);
    return host.state.room!.code;
  }

  /// Checks that a client only ever received its own seat's view.
  void expectPrivate(TestClient c, int seat) {
    var states = 0;
    for (final f in c.frames) {
      final j = jsonDecode(f) as Map<String, Object?>;
      expect(hasForbiddenKey(j), isFalse, reason: f);
      if (j['t'] == 'state') {
        states++;
        expect((j['view'] as Map)['seat'], seat);
      }
    }
    expect(states, greaterThan(0));
    expect(server.auditor.violations, isEmpty);
  }

  test('create, start with bots, full match over the socket, rematch, '
      'leave', () async {
    final host = client('host1', name: 'Rahul');
    final code = await createRoom(host);
    expect(code, matches(RegExp(r'^[0-9]{6}$')));
    var s = host.state;
    expect(s.isHost, isTrue);
    expect(s.mySeat, 0);
    expect(s.names[0], 'Rahul');
    expect(s.names.sublist(1), [null, null, null]);
    expect(s.room!.botDifficulty, BotDifficulty.easy);
    // The room is saved for resume after an app kill.
    expect(host.store.activeRoom?.roomCode, code);
    expect(host.store.activeRoom?.roomId, s.room!.roomId);
    expect(host.store.activeRoom?.game, OnlineGame.twentyNine);
    // Room lifetime: a new room closes at its age cap (12 h by default).
    final closes = s.roomClosesAtLocal!;
    final in12h = DateTime.now().add(const Duration(hours: 12));
    expect((closes - in12h.millisecondsSinceEpoch).abs(), lessThan(60000));
    expect(s.room!.closesBecause, 'expired');
    expect(s.room!.idleClosesAt, isNull);

    expect(await host.ctrl.setBots(BotDifficulty.hard), isNull);
    expect(host.state.room!.botDifficulty, BotDifficulty.hard);

    expect(await host.ctrl.start(), isNull);
    s = await host.until((s) => s.match != null, what: 'first state');
    expect(s.playing, isTrue);
    expect(s.names.sublist(1), ['Bot', 'Bot', 'Bot']);
    expect(s.connected, [true, true, true, true]);

    final moves = await host.autoplay(stop: isMatchOver);
    expect(moves, greaterThan(10));
    s = host.state;
    expect(s.match!.view.winnerTeam, isNotNull);
    expect(s.legal, isEmpty);
    expect(s.pending, isNull);
    expectPrivate(host, 0);

    // Rematch: a new match in the same room (versions restart).
    final firstRoom = s.room!.roomId;
    s = await host.until((s) => s.room?.status == RoomStatus.lobby);
    // The result stays up until I vote for a rematch (the host too).
    expect(s.awaitingRematchVote, isTrue);
    expect(s.myReady, isFalse);
    expect(s.rematchVotes, (0, 1));
    expect(await host.ctrl.rematch(), isNull);
    s = await host.until((s) => s.myReady);
    expect(s.awaitingRematchVote, isFalse);
    expect(s.rematchVotes, (1, 1));
    // A post-match lobby closes when idle (15 min by default).
    expect(s.room!.idleClosesAt, isNotNull);
    expect(s.room!.closesBecause, 'idle');
    expect(
      s.roomClosesAtLocal! - DateTime.now().millisecondsSinceEpoch,
      inInclusiveRange(14 * 60000, 15 * 60000 + 5000),
    );
    expect(await host.ctrl.start(), isNull);
    s = await host.until(
      (s) => s.match != null && !s.match!.matchOver,
      what: 'rematch state',
    );
    expect(s.room!.roomId, firstRoom);
    expect(s.room!.matchNo, 2);

    expect(await host.ctrl.leave(), isNull);
    expect(host.state.room, isNull);
    expect(host.state.exit?.kind, RoomExitKind.left);
    expect(host.store.activeRoom, isNull);
  });

  test('join by code, both humans play a full match with 2 bots', () async {
    final host = client('host2', name: 'Rahul');
    final guest = client('guest2', name: 'Priya');
    final code = await createRoom(host);
    expect(await guest.ctrl.connect(), isNull);
    expect(
      await guest.ctrl.joinRoom('${code.substring(0, 3)} ${code.substring(3)}'),
      isNull,
    );
    final gs = guest.state;
    final guestSeat = gs.mySeat!;
    expect(gs.isHost, isFalse);
    expect(gs.names[0], 'Rahul');
    expect(gs.names[guestSeat], 'Priya');
    await host.until((s) => s.names[guestSeat] == 'Priya');

    // The host cannot start until the guest is ready.
    expect(await host.ctrl.start(), friendlyError(ErrorCode.notReady));
    expect(await guest.ctrl.start(), friendlyError(ErrorCode.notHost));
    expect(await guest.ctrl.setReady(true), isNull);
    await host.until((s) => s.room!.seats[guestSeat].ready);
    expect(await host.ctrl.start(), isNull);

    await Future.wait([
      host.autoplay(stop: isMatchOver),
      guest.autoplay(stop: isMatchOver),
    ]);
    expect(
      host.state.match!.view.winnerTeam,
      guest.state.match!.view.winnerTeam,
    );
    expectPrivate(host, 0);
    expectPrivate(guest, guestSeat);
  });

  test('wrong code, bad code, room full and kicked', () async {
    final host = client('host3');
    final code = await createRoom(host);

    final lost = client('lost3');
    expect(await lost.ctrl.connect(), isNull);
    expect(
      await lost.ctrl.joinRoom(code == '999999' ? '999998' : '999999'),
      startsWith('No room with code 99999'),
    );
    expect(await lost.ctrl.joinRoom('12ab'), 'Enter the 6-digit room code.');
    expect(lost.state.room, isNull);

    final guests = [for (var i = 0; i < 3; i++) client('g3$i')];
    for (final g in guests) {
      expect(await g.ctrl.joinRoom(code), isNull);
    }
    await host.until((s) => s.room!.humanCount == 4);
    expect(await lost.ctrl.joinRoom(code), 'This room is full.');

    final victim = guests[1];
    final seat = victim.state.mySeat!;
    expect(victim.store.activeRoom, isNotNull);
    expect(await guests[0].ctrl.kick(seat), friendlyError(ErrorCode.notHost));
    expect(await host.ctrl.kick(seat), isNull);
    final vs = await victim.until((s) => s.exit != null, what: 'kicked');
    expect(vs.exit!.kind, RoomExitKind.kicked);
    expect(vs.exit!.message, 'The host removed you from the room.');
    expect(vs.room, isNull);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(victim.store.activeRoom, isNull);
    await host.until((s) => s.room!.seats[seat].isEmpty);
    // A kicked player cannot come back.
    expect(await victim.ctrl.joinRoom(code), isNotNull);
  });

  Future<TestClient> startedSolo(String uid) async {
    final host = client(uid);
    await createRoom(host);
    expect(await host.ctrl.start(), isNull);
    await host.until((s) => s.match != null);
    return host;
  }

  Future<OnlineRoomState> myTurn(TestClient c) async {
    return c.until((s) {
      if (s.handToAck != null) c.ctrl.ackHand();
      return s.legal.isNotEmpty;
    }, what: 'my turn');
  }

  Iterable<srv.ActionResult> resultsFor(String uid, String actionId) => server
      .framesTo(uid)
      .map((f) => f.msg)
      .whereType<srv.ActionResult>()
      .where((r) => r.actionId == actionId);

  Future<void> waitFor(bool Function() ok) async {
    final end = DateTime.now().add(const Duration(seconds: 5));
    while (!ok()) {
      if (DateTime.now().isAfter(end)) fail('condition never held');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test(
    'a lost send is resent with the same actionId after the timeout',
    () async {
      final host = await startedSolo('resend1');
      final s = await myTurn(host);
      // The turn ring gets its full length with the deadline.
      expect(s.turnDeadlineLocal, isNotNull);
      expect(s.turnLimit, isNotNull);
      expect(s.turnLimit!.inSeconds, inInclusiveRange(30, 45));
      final sentIds = <String>[];
      var dropped = false;
      host.socket.debugOutbound = (m) {
        if (m is ActionMsg) {
          sentIds.add(m.actionId);
          if (!dropped) {
            dropped = true;
            return null; // Lost on the way.
          }
        }
        return m;
      };
      final move = s.legal.first;
      final played = host.ctrl.play(move);
      expect(host.state.pending, isNotNull);
      expect(host.state.inputLocked, isTrue);
      expect(host.state.legal, isEmpty);
      expect(await played, isNull);
      // Input stays locked until the new state arrives.
      await host.until((s) => s.pending == null);
      expect(sentIds.length, greaterThanOrEqualTo(2));
      expect(sentIds.toSet().length, 1);
      final results = resultsFor('resend1', sentIds.first).toList();
      expect(results.where((r) => r.accepted && !r.duplicate).length, 1);
      expect(results.every((r) => r.accepted), isTrue);
      expect(host.state.pending, isNull);
      expect(
        host.state.match!.stateVersion,
        greaterThan(s.match!.stateVersion),
      );
    },
  );

  test('reconnect resends the pending move once; the server never applies '
      'it twice', () async {
    final host = await startedSolo('recon1');
    final s = await myTurn(host);
    final v0 = s.match!.stateVersion;
    // The server's answers are lost (dead downstream) until the reconnect's
    // `welcome`. Dropping everything until then (not just until the sever)
    // keeps a bot move or timeout `state` that the server sends after our
    // move from clearing `pending` before the reconnect, which would leave
    // nothing to resend.
    var downstreamDead = true;
    host.socket.debugDropInbound = (m) {
      if (m is WelcomeMsg) {
        downstreamDead = false;
        return false;
      }
      return downstreamDead;
    };
    final ids = <String>[];
    host.socket.debugOutbound = (m) {
      if (m is ActionMsg) ids.add(m.actionId);
      return m;
    };
    final played = host.ctrl.play(s.legal.first);
    final actionId = host.state.pending!.actionId;
    // Wait until the server applied it.
    await waitFor(() => resultsFor('recon1', actionId).isNotEmpty);
    expect(host.state.pending, isNotNull);
    // Now the network drops; the client reconnects and resends.
    server.proxy.severAll();
    await host.until((s) => s.connection == ConnectionStatus.reconnecting);
    expect(host.state.inputLocked, isTrue);
    expect(await played, isNull);
    await host.until((s) => s.online && s.pending == null);
    expect(ids.toSet(), {actionId});
    expect(ids.length, greaterThanOrEqualTo(2));
    // The resent copy is answered as a duplicate (never applied again). A
    // resend written to the dying socket may never reach the server, so
    // count what the server answered, not what the client wrote.
    await waitFor(() => resultsFor('recon1', actionId).any((r) => r.duplicate));
    final results = resultsFor('recon1', actionId).toList();
    expect(results.where((r) => r.accepted && !r.duplicate).length, 1);
    expect(results.length, lessThanOrEqualTo(ids.length));
    expect(results.every((r) => r.accepted), isTrue);
    expect(host.state.match!.stateVersion, greaterThan(v0));
    expect(host.socket.connectCount, greaterThanOrEqualTo(2));
    // The match goes on.
    await host.autoplay(stop: isMatchOver);
    expectPrivate(host, 0);
  });

  test(
    'a stale version is answered with "The table changed. Try again"',
    () async {
      final host = await startedSolo('stale1');
      final s = await myTurn(host);
      var once = false;
      host.socket.debugOutbound = (m) {
        if (m is ActionMsg && !once) {
          once = true;
          return ActionMsg(
            actionId: m.actionId,
            expectedVersion: m.expectedVersion - 1,
            move: m.move,
            rid: m.rid,
          );
        }
        return m;
      };
      final text = await host.ctrl.play(s.legal.first);
      expect(text, 'The table changed. Try again.');
      expect(host.state.notice, 'The table changed. Try again.');
      expect(host.state.pending, isNull);
      // Still my turn after the resync; the retry goes through.
      final again = await myTurn(host);
      expect(again.match!.stateVersion, s.match!.stateVersion);
      expect(await host.ctrl.play(again.legal.first), isNull);
      host.ctrl.clearNotice();
      expect(host.state.notice, isNull);
    },
  );

  test('server restart (close 1012) then resume and finish', () async {
    final host = await startedSolo('restart1');
    await myTurn(host);
    final roomId = host.state.room!.roomId;
    final v = host.state.match!.stateVersion;
    await server.restart(retryAfterMs: 50);
    await host.until(
      (s) =>
          s.connection == ConnectionStatus.online &&
          host.socket.lastCloseCode == ServerCloseCodes.restart &&
          (s.match?.stateVersion ?? -1) >= v,
      what: 'resumed after restart',
    );
    expect(host.state.room!.roomId, roomId);
    expect(host.socket.lastCloseCode, 1012);
    await host.autoplay(stop: isMatchOver);
    expectPrivate(host, 0);
  });

  test('resume after an app kill from the saved active room', () async {
    final store = MemoryOnlineStore(
      identity: const OnlineIdentity(uid: 'kill1', displayName: 'Rahul'),
    );
    final first = client('kill1', store: store);
    await createRoom(first);
    expect(await first.ctrl.start(), isNull);
    await first.until((s) => s.match != null);
    final roomId = first.state.room!.roomId;
    clients.remove(first);
    await first.dispose(); // App killed.
    expect(store.activeRoom?.roomId, roomId);

    final second = client('kill1', store: store);
    expect(await second.ctrl.connect(), isNull);
    final s = await second.until(
      (s) => s.room != null && s.match != null,
      what: 'resumed',
    );
    expect(s.room!.roomId, roomId);
    expect(s.resuming, isFalse);
    await second.autoplay(stop: isMatchOver);
  });

  test('the server seat is found again even without the saved file', () async {
    final first = client('lostfile');
    await createRoom(first);
    final roomId = first.state.room!.roomId;
    clients.remove(first);
    await first.dispose();
    // A fresh install of the same identity, with no active_room.json.
    final again = client('lostfile');
    expect(await again.ctrl.connect(), isNull);
    final s = await again.until((s) => s.room != null, what: 'auto-resume');
    expect(s.room!.roomId, roomId);
  });

  test(
    'opening the room on a second device replaces the first (4002)',
    () async {
      final a = client('dup1');
      await createRoom(a);
      final b = client(
        'dup1',
        store: MemoryOnlineStore(
          identity: const OnlineIdentity(uid: 'dup1', displayName: 'Again'),
          activeRoom: a.store.activeRoom,
        ),
      );
      expect(await b.ctrl.connect(), isNull);
      await b.until((s) => s.room != null);
      final as = await a.until((s) => s.exit != null, what: 'replaced');
      expect(as.exit!.kind, RoomExitKind.replaced);
      expect(a.state.connection, ConnectionStatus.replaced);
      // No reconnect loop on the replaced device.
      final n = a.socket.connectCount;
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(a.socket.connectCount, n);
    },
  );

  test('an old app version is refused without reconnect loops', () async {
    await server.restart(
      config: const srv.ServerConfig(minAppVersion: '2.0.0'),
    );
    final old = client('old1');
    expect(await old.ctrl.connect(), 'Update the app to play online.');
    expect(old.state.connection, ConnectionStatus.upgradeRequired);
    expect(old.state.exit?.kind, RoomExitKind.upgradeRequired);
    expect(old.socket.minAppVersion, '2.0.0');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(old.socket.connectCount, 1);
  });

  test('a closed room seen at resume clears the saved room', () async {
    final store = MemoryOnlineStore(
      identity: const OnlineIdentity(uid: 'gone1', displayName: 'Rahul'),
      activeRoom: ActiveRoom(
        roomId: 'r_aaaaaaaaaaaaaaaaaaaa',
        roomCode: '123456',
        serverUrl: server.wsUri.toString(),
        joinedAt: DateTime(2026),
      ),
    );
    final c = client('gone1', store: store);
    expect(await c.ctrl.connect(), isNull);
    final s = await c.until((s) => s.exit != null, what: 'room gone');
    expect(s.exit!.kind, RoomExitKind.closed);
    expect(s.room, isNull);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(store.activeRoom, isNull);
    // Still usable: create a new room.
    expect(await c.ctrl.createRoom(BotDifficulty.easy), isNull);
  });

  test('messages queue while collecting and apply in order after', () async {
    final host = await startedSolo('collect1');
    host.ctrl.holdAfterTrick = true;
    // Play until a trick completes: the controller holds by itself.
    await host.autoplay(stop: (s) => s.collecting);
    final held = host.state;
    expect(held.match!.completedTrick, isTrue);
    expect(held.inputLocked, isTrue);
    expect(held.legal, isEmpty);
    final heldVersion = held.match!.stateVersion;
    // Bots keep playing on the server; nothing is applied meanwhile.
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(host.state.match!.stateVersion, heldVersion);
    host.ctrl.setCollecting(false);
    // Queued states apply in order (each exactly one version on, so the
    // previous view is always available for the presentation).
    final versions = <int>[];
    final sub = host.container.listen<OnlineRoomState>(onlineRoomProvider, (
      _,
      n,
    ) {
      final m = n.match;
      if (m != null && (versions.isEmpty || versions.last != m.stateVersion)) {
        versions.add(m.stateVersion);
      }
    });
    await host.until((s) => s.collecting || s.legal.isNotEmpty);
    sub.close();
    for (var i = 1; i < versions.length; i++) {
      expect(versions[i], versions[i - 1] + 1);
    }
    expect(host.state.match!.stateVersion, greaterThan(heldVersion));
  });

  test(
    'the host leaves the lobby: everyone hears who the new host is',
    () async {
      final host = client('hc-host', name: 'Rahul');
      final priya = client('hc-priya', name: 'Priya');
      final amit = client('hc-amit', name: 'Amit');
      final code = await createRoom(host);
      expect(await priya.ctrl.joinRoom(code), isNull);
      expect(await amit.ctrl.joinRoom(code), isNull);
      await host.until((s) => s.room!.humanCount == 3);
      expect(host.state.hostChange, isNull);

      expect(await host.ctrl.leave(), isNull);
      final p = await priya.until((s) => s.hostChange != null && s.isHost);
      expect(p.hostChange!.youAreHost, isTrue);
      expect(p.hostChange!.previousName, 'Rahul');
      expect(p.hostChange!.reason, 'left');
      expect(p.hostChange!.message, 'Rahul left. You are now the host.');
      final a = await amit.until(
        (s) => s.hostChange != null && s.room!.hostSeat == p.mySeat,
      );
      expect(a.hostChange!.youAreHost, isFalse);
      expect(a.hostChange!.message, 'Rahul left. Priya is now the host.');
      amit.ctrl.clearHostChange();
      expect(amit.state.hostChange, isNull);
    },
  );

  test('hand pause: ack counts, and a resume during the pause still shows '
      'the result', () async {
    await server.restart(
      config: const srv.ServerConfig(
        botDelay: Duration(milliseconds: 2),
        botJitter: Duration.zero,
        trickHold: Duration(milliseconds: 1),
        revealPause: Duration(milliseconds: 1),
        handPause: Duration(seconds: 60),
      ),
    );
    final store = MemoryOnlineStore(
      identity: const OnlineIdentity(uid: 'ha-guest', displayName: 'Priya'),
    );
    final host = client('ha-host', name: 'Rahul');
    final guest = client('ha-guest', store: store);
    final code = await createRoom(host);
    expect(await guest.ctrl.connect(), isNull);
    expect(await guest.ctrl.joinRoom(code), isNull);
    final g = guest.state.mySeat!;
    expect(await guest.ctrl.setReady(true), isNull);
    await host.until((s) => s.room!.seats[g].ready);
    expect(await host.ctrl.start(), isNull);
    bool handOver(OnlineRoomState s) => s.handToAck != null;
    await Future.wait([
      host.autoplay(stop: handOver),
      guest.autoplay(stop: handOver),
    ]);
    final hand = host.state.handToAck!;
    expect(guest.state.handToAck, hand);
    var hs = await host.until((s) => s.handAck != null);
    expect(hs.handAck!.hand, hand);
    expect(hs.handAck!.acked, isEmpty);
    expect(hs.handAck!.needed, [0, g]..sort());

    // The guest's app dies during the pause and comes back: the resync
    // has no handEnded event, yet the result is still prompted.
    clients.remove(guest);
    await guest.dispose();
    await host.until((s) => s.handAck?.needed.length == 1);
    final again = client('ha-guest', store: store);
    expect(await again.ctrl.connect(), isNull);
    final gs = await again.until(
      (s) => s.match != null && s.handToAck != null,
      what: 'result prompted after resume',
    );
    expect(gs.handToAck, hand);
    expect(gs.handAck!.acked, isEmpty);
    await host.until((s) => s.handAck?.needed.length == 2);

    // "Ready 1/2" for everyone once the host continues.
    host.ctrl.ackHand();
    final seen = await again.until((s) => s.handAck?.acked.length == 1);
    expect(seen.handAck!.acked, [0]);
    expect(seen.handToAck, hand); // still mine to acknowledge
    expect(host.state.handToAck, isNull); // not prompted again
    again.ctrl.ackHand();
    await host.until((s) => s.match!.pauseUntil == null, what: 'pause over');
    expect(host.state.handAck, isNull);
    expect(host.state.handToAck, isNull);
  });

  test('reconnect attempts count up while the server is unreachable', () async {
    final host = client('att1');
    await createRoom(host);
    final attempts = <int>[];
    final sub = host.socket.attemptChanges.listen(attempts.add);
    final port = server.proxy.targetPort;
    server.proxy.targetPort = 1; // Nothing listens there.
    server.proxy.severAll();
    final s = await host.until(
      (s) => s.reconnectAttempt >= 3,
      what: 'three attempts',
    );
    expect(s.connection, ConnectionStatus.reconnecting);
    expect(s.nextRetryAt, isNotNull);
    // Nothing answers: "can't reach the server", and no seat reads as
    // connected while we are the ones offline.
    expect(s.serverUnreachable, isTrue);
    expect(s.seatsConnectionKnown, isFalse);
    expect(s.connected, [false, false, false, false]);
    expect(attempts.take(3), [1, 2, 3]);
    server.proxy.targetPort = port;
    final back = await host.until((s) => s.online, what: 'back online');
    expect(back.reconnectAttempt, 0);
    expect(back.nextRetryAt, isNull);
    expect(back.serverUnreachable, isFalse);
    expect(back.connected[0], isTrue);
    expect(attempts.last, 0);
    await sub.cancel();
  });
}
