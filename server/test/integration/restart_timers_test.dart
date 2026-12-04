import 'dart:io';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/testing.dart';
import 'package:test/test.dart';

import '../net/support.dart';
import 'fake_time_support.dart';

/// S2's note: with TimerPolicy, a shut-down server's room actors must not
/// commit afterwards (its timers would otherwise take seats, time out
/// turns or close the room in the store the next server is using).
void main() {
  test(
      'restart A→B on one SQLite file with TimerPolicy: after shutdown A '
      'never commits again (every A timer fired); B resumes the match',
      () async {
    final dir = Directory.systemTemp.createTempSync('cg_restart_');
    final path = '${dir.path}/rooms.db';
    final config = fakeTimeConfig(path);
    final clockA = FakeClock();
    // A keeps its own connection open after shutdown: the worst case of a
    // lingering old process.
    final storeA = SqliteRoomStore.open(path);
    final a = await TestServer.start(
        config: config,
        store: storeA,
        clock: clockA,
        limits: fastClientLimits,
        seed: 61);
    final (ps, proxies) = await connectViaProxies(a, 4, 61);
    final roomId = await seatAndStart(ps);
    final actorA = soleActor(a);
    expect(actorA.policy, isA<TimerPolicy>());
    await FakeTimePump(clockA, a, ps).until(
        () => actorA.room.match!.state.stateVersion >= 15,
        reason: 'v15 on A');
    expect(clockA.pendingTimers, greaterThan(0));

    await a.stop(closeStore: false);
    expect(actorA.isGone, isTrue);
    expect(a.registry.actors, isEmpty);
    final row = (await storeA.loadRoom(roomId))!;
    final commits = storeA.commitCount;
    final actions = (await storeA.loadActions(roomId)).length;
    final before = row.revision;
    // Every timer A ever armed falls due: turn timers, disconnect graces
    // (all four players are gone from A), idle close, sweep, room age.
    clockA.advance(const Duration(hours: 13));
    await actorA.whenIdle();
    expect(storeA.commitCount, commits, reason: 'A committed after shutdown');
    final row2 = (await storeA.loadRoom(roomId))!;
    expect(row2.revision, before);
    expect(row2.status, 'playing');
    expect((await storeA.loadActions(roomId)).length, actions);

    // Server B: a fresh boot on the same file (its own connection),
    // rooms loaded at boot.
    final clockB = FakeClock(startMs: clockA.nowMs());
    final b = await TestServer.start(
        config: config, clock: clockB, limits: fastClientLimits, seed: 62);
    expect(soleActor(b).roomId, roomId);
    expect(soleActor(b).revision, before);
    for (final x in proxies) {
      x.targetPort = b.port;
    }
    final vBefore = soleActor(b).room.match!.state.stateVersion;
    for (final p in ps) {
      await p.until(() =>
          p.history.length >= 2 &&
          !p.client!.isDone &&
          (p.lastState?.stateVersion ?? 0) >= vBefore &&
          identical(p.client, p.history.last) &&
          p.client!.messages.whereType<StateMsg>().isNotEmpty);
    }
    final actorB = soleActor(b);
    await FakeTimePump(clockB, b, ps).until(
        () => actorB.room.match!.state.stateVersion > vBefore + 12,
        reason: 'B moves on');
    for (final s in actorB.room.seats) {
      expect(s.control, SeatControl.human, reason: 'everyone came back');
    }
    // A's clock again, while B is committing: still nothing from A.
    clockA.advance(const Duration(hours: 1));
    await actorA.whenIdle();
    expect(storeA.commitCount, commits);

    for (final p in ps) {
      expect(p.history.first.closeCode, CloseCodes.restart);
    }
    await checkLog(b.app.store, roomId, ps);
    checkClean(a, ps);
    checkClean(b, ps);
    for (final p in ps) {
      await p.stop();
    }
    for (final x in proxies) {
      await x.close();
    }
    await b.stop();
    await storeA.close();
    dir.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 4)));
}
