/// Helpers for socket tests whose server runs on a [FakeClock]: a pump
/// that advances fake time only while the server and the clients are
/// quiet, seating helpers, and the action-log checks.
library;

import 'dart:async';
import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/testing.dart';
import 'package:test/test.dart';

import '../net/support.dart';

/// A bin-like config on a SQLite file at [path]. Socket keep-alive limits
/// are lifted because the fake clock jumps minutes at a time and the test
/// clients send no pings; the room timers keep their production values
/// unless [turnTimeout] is given.
ServerConfig fakeTimeConfig(String path,
        {Duration turnTimeout = const Duration(seconds: 30)}) =>
    ServerConfig(
      store: StoreKind.sqlite,
      sqlitePath: path,
      turnTimeout: turnTimeout,
      helloDeadline: const Duration(days: 1),
      pingTimeout: const Duration(days: 1),
      idleSocketClose: const Duration(days: 1),
    );

/// Advances [clock] to its next timer whenever nothing is happening: no
/// frame sent or received for a few polls, every room idle, no connected
/// human-controlled (and [WsPlayer.playing]) player on turn, and no player
/// reconnecting. So bots, timeouts and graces fire in fake time while real
/// socket traffic always gets to finish first.
class FakeTimePump {
  FakeTimePump(this.clock, this.server, this.players);

  final FakeClock clock;
  final TestServer server;
  final List<WsPlayer> players;

  int _signature() =>
      server.framesTapped +
      players.fold<int>(
          0,
          (n, p) =>
              n + p.history.fold<int>(0, (m, c) => m + c.messages.length));

  /// A player that will act or reconnect by itself shortly.
  bool _someoneBusy() {
    for (final p in players) {
      if (!p.stopped && p.autoReconnect) {
        final c = p.client;
        if (c == null || c.isDone) return true;
      }
    }
    for (final a in server.registry.actors) {
      final s = a.room.match?.state;
      if (s == null || a.room.status != RoomStatus.playing) continue;
      final t = s.turn;
      if (t == null) continue;
      final seat = a.room.seats[t];
      if (!seat.isHuman ||
          seat.control != SeatControl.human ||
          !a.isConnected(t)) {
        continue;
      }
      for (final p in players) {
        if (p.uid == seat.uid && p.playing) return true;
      }
    }
    return false;
  }

  Future<void> until(bool Function() cond,
      {Duration timeout = const Duration(seconds: 120),
      String reason = ''}) async {
    final deadline = DateTime.now().add(timeout);
    var sig = -1, quiet = 0, busy = 0;
    while (!cond()) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException('pump: "$reason" not reached in $timeout');
      }
      await Future<void>.delayed(const Duration(milliseconds: 2));
      final now = _signature();
      if (now != sig) {
        sig = now;
        quiet = 0;
        continue;
      }
      if (++quiet < 4) continue;
      await Future.wait([
        for (final a in server.registry.actors.toList()) a.whenIdle()
      ]);
      if (_signature() != sig || cond()) continue;
      // Give an acting/reconnecting player up to ~2 s of real time.
      if (_someoneBusy() && ++busy < 400) continue;
      busy = 0;
      quiet = 0;
      clock.advanceToNextTimer();
    }
  }
}

/// [n] connected players (`hello` answered), each through its own
/// [TcpProxy] so a test can sever one or move all of them to a new server.
Future<(List<WsPlayer>, List<TcpProxy>)> connectViaProxies(
    TestServer ts, int n, int seed) async {
  final rng = Random(seed);
  final proxies = [for (var i = 0; i < n; i++) await TcpProxy.start(ts.port)];
  final ps = [
    for (var i = 0; i < n; i++)
      WsPlayer(
        uid: 'e$seed-u$i',
        rng: Random(rng.nextInt(1 << 30)),
        uriFor: () => proxies[i].wsUri,
      )
  ];
  for (final p in ps) {
    await p.connect();
    await p.until(() => p.client!.messages.whereType<Welcome>().isNotEmpty);
  }
  return (ps, proxies);
}

/// Seats [players] (players[0] hosts), readies everyone, starts; returns
/// the roomId once every player has the first `state`.
Future<String> seatAndStart(List<WsPlayer> players) async {
  final host = players.first;
  host.send(const CreateRoom(rid: 'c', botDifficulty: BotDifficulty.easy));
  await host.until(() => host.lastRoom != null);
  final code = host.lastRoom!.info.code;
  for (final p in players.skip(1)) {
    p.send(JoinRoom(code: code));
    await p.until(() => p.lastRoom != null);
    p.send(const Ready(ready: true));
  }
  await host.until(() =>
      host.lastRoom!.info.seats
          .where((s) => s.kind == 'human' && s.ready)
          .length ==
      players.length);
  host.send(const Start());
  for (final p in players) {
    await p.until(() => p.lastState != null);
  }
  return host.lastRoom!.info.roomId;
}

/// No human action id applied twice, every one sent by a player, and the
/// versions in the log strictly consecutive per match.
Future<void> checkLog(
    RoomStore store, String roomId, List<WsPlayer> ps) async {
  final log = await store.loadActions(roomId);
  final human = log.where((a) => a.source == 'human').toList();
  final ids = human.map((a) => a.actionId).toList();
  expect(ids.toSet().length, ids.length, reason: 'an action applied twice');
  final sent = {for (final p in ps) ...p.sentActionIds};
  expect(sent.containsAll(ids), isTrue);
  final byMatch = <int, List<int>>{};
  for (final a in log) {
    byMatch.putIfAbsent(a.matchNo, () => []).add(a.stateVersion);
  }
  for (final vs in byMatch.values) {
    for (var i = 1; i < vs.length; i++) {
      expect(vs[i], vs[i - 1] + 1, reason: 'version gap/repeat in log');
    }
  }
}

/// No privacy violation, no bad frame, no version regression, no
/// `internal` error.
void checkClean(TestServer ts, List<WsPlayer> ps) {
  expect(ts.auditor.violations, isEmpty);
  for (final p in ps) {
    for (final c in p.history) {
      expect(c.badFrames, isEmpty, reason: p.uid);
    }
    expect(p.versionRegressions, 0, reason: p.uid);
    expect(p.errors.where((e) => e == 'internal'), isEmpty);
  }
}

RoomActor soleActor(TestServer ts) => ts.registry.actors.single;
