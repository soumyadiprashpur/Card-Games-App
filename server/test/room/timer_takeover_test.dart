// S3: disconnect grace and bot takeover, automatic reclaim at the trick
// boundary, reload from the store (§3.5), host migration, idle closes.
import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/testing.dart';
import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

import '../support/harness.dart';

// ------------------------------------------------------------- helpers

Future<(Harness, List<SimClient>)> timedRoom({
  int humans = 2,
  int seed = 1,
  bool playMoves = true,
  bool start = true,
  FakeClock? clock,
  InMemoryRoomStore? store,
}) async {
  final h = Harness(
      seed: seed,
      clock: clock,
      store: store,
      policyFactory: TimerPolicy.new);
  final cs = <SimClient>[];
  for (var i = 0; i < humans; i++) {
    cs.add(await h.client('u$i', name: 'Player$i', playMoves: playMoves));
  }
  final code = await createRoom(cs[0]);
  for (final c in cs.skip(1)) {
    h.clock.advance(const Duration(milliseconds: 1)); // distinct joinedAt
    await c.send(JoinRoom(code: code));
    await c.send(const Ready(ready: true));
  }
  if (start) {
    await cs[0].send(const Start(rid: 'go'));
    expect(lastOf<RoomMsg>(cs[0]).info.status, 'playing');
  }
  return (h, cs);
}

RoomActor actorOf(Harness h) => h.registry.actors.single;
MatchState stateOf(Harness h) => actorOf(h).room.match!.state;

Future<SimClient> reconnect(Harness h, String uid, String roomId,
    {bool playMoves = true}) async {
  final c = SimClient(
      uid: uid,
      name: 'Back $uid',
      registry: h.registry,
      clock: h.clock,
      rng: Random(uid.hashCode),
      playMoves: playMoves);
  h.attachAuditor(c.outbox, uid);
  h.clients.add(c);
  await c.hello(roomId: roomId);
  return c;
}

/// Drives connected [only] clients and timers until [done] (bounded).
Future<void> runUntil(Harness h, bool Function() done,
        {required List<SimClient> only}) =>
    h.run(done, only: only);

/// Advances in small steps, letting [only] act, for [total] of fake time.
Future<void> runFor(Harness h, Duration total,
    {required List<SimClient> only}) async {
  final end = h.clock.nowMs() + total.inMilliseconds;
  while (true) {
    await h.idle();
    var acted = false;
    for (final c in only) {
      if (await c.step()) acted = true;
    }
    if (acted) continue;
    final next = h.clock.nextDueMs;
    if (next == null || next > end) break;
    h.clock.advanceToNextTimer();
  }
  h.clock.advance(Duration(milliseconds: end - h.clock.nowMs()));
  await h.idle();
}

void main() {
  group('disconnect grace', () {
    test('grace expires → bot takes the seat; reconnect reclaims at the '
        'next trick boundary', () async {
      final (h, cs) = await timedRoom(seed: 31);
      final a = actorOf(h);
      final roomId = a.roomId;
      final u1 = a.room.seatOf('u1')!;
      await h.run(() => stateOf(h).stateVersion >= 3);
      await cs[1].session.connectionClosed();
      await h.idle();
      final roomMsg = lastOf<RoomMsg>(cs[0]).info;
      expect(roomMsg.seats[u1].connected, isFalse);
      expect(roomMsg.seats[u1].control, 'human');

      await runFor(h, const Duration(seconds: 59), only: [cs[0]]);
      expect(a.room.seats[u1].control, SeatControl.human,
          reason: 'still within grace');
      await runFor(h, const Duration(seconds: 1), only: [cs[0]]);
      expect(a.room.seats[u1].control, SeatControl.bot);
      expect(a.room.seats[u1].away, isFalse, reason: 'disconnect, not away');
      expect(lastOf<RoomMsg>(cs[0]).info.seats[u1].control, 'bot');

      // The bot plays u1's seat with normal pacing.
      final v = stateOf(h).stateVersion;
      await runUntil(h, () => stateOf(h).stateVersion > v + 8, only: [cs[0]]);
      final log = await h.store.loadActions(roomId);
      expect(log.where((e) => e.seat == u1 && e.source == 'bot'), isNotEmpty);

      // Reconnect mid-trick: still the bot's until the trick completes.
      await runUntil(h, () => stateOf(h).currentTrick.isNotEmpty,
          only: [cs[0]]);
      final back = await reconnect(h, 'u1', roomId);
      await h.idle();
      expect(a.room.seats[u1].control, SeatControl.bot);
      await runUntil(
          h, () => a.room.seats[u1].control == SeatControl.human,
          only: [cs[0], back]);
      expect(stateOf(h).currentTrick, isEmpty, reason: 'at a boundary');
      expect(lastOf<RoomMsg>(back).info.seats[u1].control, 'human');
      // And the player plays again.
      final before = back.accepted;
      await runUntil(h, () => back.accepted > before, only: [cs[0], back]);
      h.expectNoLeaks();
    });

    test('start with botForAbsent: the offline seat starts with the bot, '
        'connected players must still be ready; reclaim on reconnect',
        () async {
      final (h, cs) = await timedRoom(humans: 3, seed: 33, start: false);
      final a = actorOf(h);
      final roomId = a.roomId;
      final u1 = a.room.seatOf('u1')!;
      final u2 = a.room.seatOf('u2')!;
      // u2 is offline and not ready; u1 is connected but not ready.
      await cs[2].send(const Ready(ready: false));
      await cs[1].send(const Ready(ready: false));
      await cs[2].session.connectionClosed();
      await h.idle();
      await cs[0].send(const Start());
      expect(lastError(cs[0]).code, ErrorCode.notReady);
      await cs[0].send(const Start(botForAbsent: true));
      expect(lastError(cs[0]).code, ErrorCode.notReady,
          reason: 'u1 is here and not ready');
      expect(a.room.status, RoomStatus.lobby);

      await cs[1].send(const Ready(ready: true));
      await cs[0].send(const Start(rid: 'go', botForAbsent: true));
      final info = lastOf<RoomMsg>(cs[0]).info;
      expect(info.status, 'playing');
      expect(info.seats[u2].kind, 'human', reason: 'still their seat');
      expect(info.seats[u2].control, 'bot');
      expect(info.seats[u1].control, 'human');
      expect(a.room.seats[u2].away, isFalse);

      // The bot plays u2's seat.
      await runUntil(h, () => stateOf(h).stateVersion > 8,
          only: [cs[0], cs[1]]);
      final log = await h.store.loadActions(roomId);
      expect(log.where((e) => e.seat == u2 && e.source == 'bot'), isNotEmpty);

      // u2 comes back: the seat returns at a trick boundary.
      final back = await reconnect(h, 'u2', roomId);
      await runUntil(h, () => a.room.seats[u2].control == SeatControl.human,
          only: [cs[0], cs[1], back]);
      expect(stateOf(h).currentTrick, isEmpty, reason: 'at a boundary');
      h.expectNoLeaks();
    });

    test('reconnect within grace: control never lost', () async {
      final (h, cs) = await timedRoom(seed: 32);
      final a = actorOf(h);
      final u1 = a.room.seatOf('u1')!;
      await h.run(() => stateOf(h).stateVersion >= 3);
      await cs[1].session.connectionClosed();
      await runFor(h, const Duration(seconds: 40), only: [cs[0]]);
      final back = await reconnect(h, 'u1', a.roomId);
      await runFor(h, const Duration(seconds: 90), only: [cs[0], back]);
      expect(a.room.seats[u1].control, SeatControl.human);
      final log = await h.store.loadActions(a.roomId);
      expect(log.where((e) => e.seat == u1 && e.source == 'bot'), isEmpty);
      h.expectNoLeaks();
    });

    test('grace that runs out while nobody is connected applies when a '
        'human returns (no commit while paused)', () async {
      final (h, cs) = await timedRoom(seed: 33);
      final a = actorOf(h);
      final u1 = a.room.seatOf('u1')!;
      await h.run(() => stateOf(h).stateVersion >= 3);
      await cs[1].session.connectionClosed();
      await cs[0].session.connectionClosed();
      await h.idle();
      final commits = h.store.commitCount;
      h.clock.advance(const Duration(minutes: 2));
      await h.idle();
      expect(h.store.commitCount, commits);
      expect(a.room.seats[u1].control, SeatControl.human);
      final back = await reconnect(h, 'u0', a.roomId);
      await h.idle();
      expect(a.room.seats[u1].control, SeatControl.bot);
      expect(a.room.seats[a.room.seatOf('u0')!].control, SeatControl.human);
      await runUntil(h, () => stateOf(h).stateVersion > 10, only: [back]);
      h.expectNoLeaks();
    });

    test('room reloaded from the store: every seat\'s grace starts at load',
        () async {
      final (h, cs) = await timedRoom(seed: 34);
      final roomId = actorOf(h).roomId;
      await h.run(() => stateOf(h).stateVersion >= 3);
      // "Restart": a new registry on the same store; the old process (its
      // timers live on the old clock) is gone.
      final clock2 = FakeClock(startMs: h.clock.nowMs());
      final h2 = Harness(
          seed: 34,
          clock: clock2,
          store: h.store,
          policyFactory: TimerPolicy.new);
      clock2.advance(const Duration(seconds: 5));
      final c0 = await reconnect(h2, 'u0', roomId);
      final a2 = actorOf(h2);
      final u1 = a2.room.seatOf('u1')!;
      expect(a2.policy, isA<TimerPolicy>());
      await runFor(h2, const Duration(seconds: 59), only: [c0]);
      expect(a2.room.seats[u1].control, SeatControl.human);
      await runFor(h2, const Duration(seconds: 1), only: [c0]);
      expect(a2.room.seats[u1].control, SeatControl.bot,
          reason: 'u1 never came back within 60 s of the load');
      expect(a2.room.seats[a2.room.seatOf('u0')!].control, SeatControl.human);
      h2.expectNoLeaks();
    });
  });

  group('host migration', () {
    test('host disconnected 60 s in the lobby → earliest-joined connected '
        'human; old host keeps the seat', () async {
      final (h, cs) = await timedRoom(humans: 3, seed: 35, start: false);
      final a = actorOf(h);
      expect(a.room.hostUid, 'u0');
      await cs[0].session.connectionClosed();
      h.clock.advance(const Duration(seconds: 59));
      await h.idle();
      expect(a.room.hostUid, 'u0');
      h.clock.advance(const Duration(seconds: 1));
      await h.idle();
      expect(a.room.hostUid, 'u1', reason: 'u1 joined before u2');
      expect(a.room.seatOf('u0'), isNotNull);
      final info = lastOf<RoomMsg>(cs[2]).info;
      expect(info.hostPlayerId, a.room.seats[a.room.seatOf('u1')!].playerId);
      // Everyone connected is told, right before that room message.
      for (final c in [cs[1], cs[2]]) {
        final hc = lastOf<HostChanged>(c);
        expect(hc.reason, 'disconnected');
        expect(hc.playerId, info.hostPlayerId);
        expect(hc.previousPlayerId, a.room.seats[a.room.seatOf('u0')!].playerId);
        expect(hc.previousName, a.room.seats[a.room.seatOf('u0')!].name);
        expect(hc.name, a.room.seats[a.room.seatOf('u1')!].name);
        final all = c.outbox.messages;
        expect(all.indexOf(hc), lessThan(all.lastIndexOf(lastOf<RoomMsg>(c))));
      }
      // The new host can start (u0 is not connected, so not yet: not_ready).
      await cs[1].send(const Start(rid: 's'));
      expect(lastError(cs[1]).code, ErrorCode.notReady);
      h.expectNoLeaks();
    });

    test('host back within 60 s: no migration', () async {
      final (h, cs) = await timedRoom(seed: 36, start: false);
      final a = actorOf(h);
      await cs[0].session.connectionClosed();
      h.clock.advance(const Duration(seconds: 30));
      await h.idle();
      await reconnect(h, 'u0', a.roomId);
      h.clock.advance(const Duration(seconds: 60));
      await h.idle();
      expect(a.room.hostUid, 'u0');
      h.expectNoLeaks();
    });

    test('host gone during the match → migrates once back in the lobby',
        () async {
      final (h, cs) = await timedRoom(seed: 37);
      final a = actorOf(h);
      await cs[0].session.connectionClosed();
      await h.run(() => a.room.status == RoomStatus.lobby, only: [cs[1]]);
      expect(a.room.seats[0].control, SeatControl.human,
          reason: 'post-match lobby gives seats back');
      h.clock.fireDue();
      await h.idle();
      expect(a.room.hostUid, 'u1', reason: 'host was offline > 60 s');
      expect(lastOf<RoomMsg>(cs[1]).info.hostPlayerId,
          a.room.seats[a.room.seatOf('u1')!].playerId);
      h.expectNoLeaks();
    });

    test('no other human connected: host stays; room closes idle', () async {
      final (h, cs) = await timedRoom(seed: 38, start: false);
      final a = actorOf(h);
      await cs[1].session.connectionClosed();
      await cs[0].session.connectionClosed();
      h.clock.advance(const Duration(minutes: 5));
      await h.idle();
      expect(a.room.hostUid, 'u0');
      h.clock.advance(const Duration(minutes: 10));
      await h.idle();
      expect(h.registry.actors, isEmpty);
      expect((await h.store.loadRoom(a.roomId))!.snapshot['closeReason'],
          'idle');
      h.expectNoLeaks();
    });
  });

  group('idle closes', () {
    test('post-match lobby idle for 15 min → roomClosed{idle}', () async {
      final (h, cs) = await timedRoom(humans: 1, seed: 39);
      final a = actorOf(h);
      await h.run(() => a.room.status == RoomStatus.lobby);
      h.clock.advance(const Duration(minutes: 14));
      await h.idle();
      expect(h.registry.actors, hasLength(1));
      // A commit (ready toggle) counts as activity.
      await cs[0].send(const Ready(ready: false));
      h.clock.advance(const Duration(minutes: 14));
      await h.idle();
      expect(h.registry.actors, hasLength(1));
      h.clock.advance(const Duration(minutes: 1));
      await h.idle();
      expect(h.registry.actors, isEmpty);
      expect(lastOf<RoomClosed>(cs[0]).reason, 'idle');
      h.expectNoLeaks();
    });

    test('no timers left after close', () async {
      final (h, cs) = await timedRoom(humans: 1, seed: 40, playMoves: false);
      await cs[0].session.connectionClosed();
      h.clock.advance(const Duration(minutes: 15));
      await h.idle();
      expect(h.registry.actors, isEmpty);
      expect(h.clock.pendingTimers, 0);
    });
  });
}
