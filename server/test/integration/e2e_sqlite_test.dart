import 'dart:io';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/testing.dart';
import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

import '../net/support.dart';
import 'fake_time_support.dart';

/// End to end on the bin-equivalent server: `bootServer` with STORE=sqlite
/// on a temp file, TimerPolicy, Sweeper, production bots and room timers on
/// a FakeClock, 4 socket clients, the privacy auditor on every frame.
///
/// 1. one player drops past the 60 s grace → the bot takes the seat;
/// 2. they reconnect mid-trick → the seat comes back at the trick boundary;
/// 3. a turn timeout (30 s) plays one move for an idle player;
/// 4. a Skip vote plays the rest of the hand out (unpaced, one state per
///    trick);
/// 5. the server restarts mid-match and resumes from the SQLite file.
void main() {
  test('e2e: takeover, reclaim at boundary, turn timeout, Skip, restart '
      'from SQLite', () async {
    final dir = Directory.systemTemp.createTempSync('cg_e2e_');
    // Turn timer 40 s (production: 30 s) so a dropped player times out at
    // most once inside the 60 s grace; two timeouts would mark the seat
    // `away` (which needs an explicit reclaimSeat, tested elsewhere).
    final config = fakeTimeConfig('${dir.path}/data/rooms.db',
        turnTimeout: const Duration(seconds: 40));
    final clockA = FakeClock();
    final a = await TestServer.start(
        config: config,
        clock: clockA,
        bots: InlineBotRunner(), // production bots (Easy = MediumBot)
        limits: fastClientLimits,
        seed: 71);
    expect(a.app.store, isA<SqliteRoomStore>());
    expect(a.app.sweeper!.isRunning, isTrue);
    final (ps, proxies) = await connectViaProxies(a, 4, 71);
    final roomId = await seatAndStart(ps);
    final actor = soleActor(a);
    final pump = FakeTimePump(clockA, a, ps);
    MatchState st() => actor.room.match!.state;
    int seatOf(WsPlayer p) => actor.room.seatOf(p.uid)!;

    await pump.until(() => st().stateVersion >= 8, reason: 'v8');

    // ---- 1. drop past grace → bot takeover.
    final p3 = ps[3];
    final s3 = seatOf(p3);
    p3.autoReconnect = false;
    proxies[3].severAll();
    await eventually(() => !actor.isConnected(s3), reason: 'drop seen');
    final tDrop = clockA.nowMs();
    await pump.until(() => actor.room.seats[s3].control == SeatControl.bot,
        reason: 'takeover');
    expect(clockA.nowMs() - tDrop, greaterThanOrEqualTo(60000));
    expect(actor.room.seats[s3].away, isFalse, reason: 'grace, not away');
    await ps[0].until(() => ps[0].lastRoom!.info.seats[s3].control == 'bot');

    // ---- 2. reconnect mid-trick → hand-back at the trick boundary.
    await pump.until(() => st().currentTrick.isNotEmpty, reason: 'mid-trick');
    p3.autoReconnect = true;
    await p3.connect();
    final back = p3.client!;
    await p3.until(() => back.messages.whereType<StateMsg>().isNotEmpty);
    await pump.until(() => actor.room.seats[s3].control == SeatControl.human,
        reason: 'hand-back');
    // The room message that showed the hand-back follows a state at a
    // trick boundary (same commit), and the bot made no move for s3 after.
    await p3.until(() => back.messages
        .any((m) => m is RoomMsg && m.info.seats[s3].control == 'human'));
    final msgs = back.messages;
    final iRoom = msgs.indexWhere(
        (m) => m is RoomMsg && m.info.seats[s3].control == 'human');
    expect(iRoom, greaterThan(0));
    final boundary =
        msgs.sublist(0, iRoom).whereType<StateMsg>().last;
    expect(boundary.view.currentTrick, isEmpty);
    final log1 = await a.app.store.loadActions(roomId);
    expect(
        log1.where((e) =>
            e.seat == s3 &&
            e.source == 'bot' &&
            e.stateVersion > boundary.stateVersion),
        isEmpty);
    expect(log1.where((e) => e.seat == s3 && e.source == 'bot'), isNotEmpty);

    // ---- 3. a turn timeout.
    final p1 = ps[1];
    final s1 = seatOf(p1);
    expect(actor.room.seats[s1].timeouts, 0);
    p1.playing = false;
    await pump.until(() => actor.room.seats[s1].timeouts >= 1,
        reason: 'timeout');
    p1.playing = true;
    p1.poke();
    final to = (await a.app.store.loadActions(roomId))
        .lastWhere((e) => e.seat == s1 && e.source == 'timeout');
    expect(to.actionId, 'to-${to.stateVersion - 1}');
    final announced = p1.history.last.messages.whereType<StateMsg>().lastWhere(
        (m) => m.stateVersion == to.stateVersion - 1 && m.turnSeat == s1);
    expect(announced.turnDeadline, to.atMs,
        reason: 'fired exactly at the announced deadline');
    expect(announced.legal, isNotEmpty);
    expect(actor.room.seats[s1].control, SeatControl.human);

    // ---- 4. Skip vote → play-out.
    await pump.until(
        () =>
            actor.room.status == RoomStatus.playing &&
            Engine.canSkip(st()) &&
            !actor.handPauseActive,
        reason: 'skip offered');
    for (final p in ps) {
      p.playing = false;
    }
    await Future.wait([for (final a in [actor]) a.whenIdle()]);
    final hand = st().handNumber;
    final v0 = st().stateVersion;
    final tricksLeft = 8 - st().completedTricks.length;
    final now0 = clockA.nowMs();
    final seen0 = ps[0].client!.messages.length;
    for (final p in ps) {
      p.send(const SkipVote(accept: true));
    }
    await eventually(() => st().handNumber != hand, reason: 'skip run');
    expect(clockA.nowMs(), now0, reason: 'unpaced: no time passed');
    final run = (await a.app.store.loadActions(roomId))
        .where((e) => e.stateVersion > v0)
        .toList();
    expect(run, isNotEmpty);
    for (final e in run) {
      expect(e.atMs, now0);
      expect(e.actionId, 'to-${e.stateVersion - 1}', reason: 'all human');
    }
    // One state per trick: the run's states up to the hand end.
    await ps[0].until(() => ps[0]
        .client!
        .messages
        .skip(seen0)
        .whereType<StateMsg>()
        .any((m) => m.events.any((e) => e.kind == EventKind.handEnded)));
    final runStates = <StateMsg>[];
    for (final m
        in ps[0].client!.messages.skip(seen0).whereType<StateMsg>()) {
      if (m.stateVersion <= v0) continue; // vote broadcasts
      runStates.add(m);
      if (m.events.any((e) => e.kind == EventKind.handEnded)) break;
    }
    expect(runStates.length, lessThanOrEqualTo(tricksLeft));
    expect(
        runStates
            .expand((m) => m.events)
            .where((e) => e.kind == EventKind.cardPlayed)
            .length,
        run.where((e) => e.move['type'] == 'playCard').length,
        reason: 'no event lost by batching');
    for (final s in actor.room.seats) {
      expect(s.timeouts, 0, reason: 'run moves are not timeouts');
    }
    for (final p in ps) {
      p.playing = true;
      p.poke();
    }

    // ---- 5. restart mid-match, resume from the SQLite file.
    await pump.until(() => st().stateVersion > run.last.stateVersion + 6,
        reason: 'after skip');
    final vA = st().stateVersion;
    final revA = actor.revision;
    await a.stop(); // closes A's SQLite connection, like a real restart
    final clockB = FakeClock(startMs: clockA.nowMs() + 3000);
    final b = await TestServer.start(
        config: config,
        clock: clockB,
        bots: InlineBotRunner(),
        limits: fastClientLimits,
        seed: 72);
    final actorB = soleActor(b);
    expect(actorB.roomId, roomId);
    expect(actorB.revision, revA);
    expect(actorB.room.match!.state.stateVersion, vA);
    for (final x in proxies) {
      x.targetPort = b.port;
    }
    for (final p in ps) {
      await p.until(() =>
          p.client != null &&
          !p.client!.isDone &&
          p.client!.messages.whereType<StateMsg>().isNotEmpty &&
          p.lastState!.stateVersion >= vA);
    }
    await FakeTimePump(clockB, b, ps).until(
        () => actorB.room.match!.state.stateVersion > vA + 10,
        reason: 'B moves on');
    expect(actorB.revision, greaterThan(revA));
    for (final s in actorB.room.seats) {
      expect(s.control, SeatControl.human);
    }
    for (final p in ps) {
      expect(p.restartNotices, 1);
    }

    await checkLog(b.app.store, roomId, ps);
    checkClean(a, ps);
    checkClean(b, ps);
    expect(a.auditor.statesChecked + b.auditor.statesChecked,
        greaterThan(100));
    for (final p in ps) {
      await p.stop();
    }
    for (final x in proxies) {
      await x.close();
    }
    await b.stop();
    dir.deleteSync(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 4)));
}
