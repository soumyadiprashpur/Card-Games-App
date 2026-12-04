// S3: turn timers, timeouts, away marking, the human-vs-timeout race, and
// the "no human connected" pause. All on FakeClock, privacy-audited.
import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/src/room/timer_policy.dart';
import 'package:cardgame_server/testing.dart';
import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

import '../support/harness.dart';

// ------------------------------------------------------------- helpers

Future<(Harness, List<SimClient>)> timedRoom({
  int humans = 1,
  int seed = 1,
  bool playMoves = false,
  ServerConfig config = ServerConfig.test,
}) async {
  final h =
      Harness(seed: seed, config: config, policyFactory: TimerPolicy.new);
  final cs = <SimClient>[];
  for (var i = 0; i < humans; i++) {
    cs.add(await h.client('u$i', name: 'Player$i', playMoves: playMoves));
  }
  final code = await createRoom(cs[0]);
  for (final c in cs.skip(1)) {
    await c.send(JoinRoom(code: code));
    await c.send(const Ready(ready: true));
  }
  await cs[0].send(const Start(rid: 'go'));
  expect(lastOf<RoomMsg>(cs[0]).info.status, 'playing');
  return (h, cs);
}

RoomActor actorOf(Harness h) => h.registry.actors.single;
MatchState stateOf(Harness h) => actorOf(h).room.match!.state;
TimerPolicy policyOf(Harness h) => actorOf(h).policy as TimerPolicy;
int seatOf(Harness h, SimClient c) => actorOf(h).room.seatOf(c.uid)!;

/// Advances fake time timer by timer (bots and timeouts move) until [done].
Future<void> stepUntil(Harness h, bool Function() done,
    {int maxSteps = 20000}) async {
  for (var i = 0; i < maxSteps; i++) {
    await h.idle();
    if (done()) return;
    if (!h.clock.advanceToNextTimer()) throw StateError('no timers');
  }
  throw StateError('condition not reached');
}

/// A new connection of [uid] resuming [roomId] (privacy-audited).
Future<SimClient> reconnect(Harness h, String uid, String roomId,
    {bool playMoves = false}) async {
  final c = SimClient(
      uid: uid,
      name: 'Back $uid',
      registry: h.registry,
      clock: h.clock,
      rng: Random(uid.hashCode),
      playMoves: playMoves);
  h.attachAuditor(c.outbox, uid);
  await c.hello(roomId: roomId);
  return c;
}

Duration timeoutNow(Harness h) =>
    h.config.turnTimeoutFor(stateOf(h).phase.name);

void main() {
  group('turn timer', () {
    test('deadline is announced; on expiry the bot plays to-<v>', () async {
      final (h, cs) = await timedRoom(seed: 21);
      final c = cs[0];
      await stepUntil(h, () => stateOf(h).turn == 0);
      final v = stateOf(h).stateVersion;
      final st = lastOf<StateMsg>(c);
      expect(st.stateVersion, v);
      expect(st.legal, isNotEmpty);
      expect(st.turnDeadline,
          h.clock.nowMs() + timeoutNow(h).inMilliseconds);
      expect(policyOf(h).turnDeadlineMs(), st.turnDeadline);

      h.clock.advance(timeoutNow(h) - const Duration(milliseconds: 1));
      await h.idle();
      expect(stateOf(h).stateVersion, v, reason: 'not yet');
      h.clock.advance(const Duration(milliseconds: 1));
      await h.idle();
      expect(stateOf(h).stateVersion, v + 1);
      final log = await h.store.loadActions(actorOf(h).roomId);
      expect(log.last.actionId, 'to-$v');
      expect(log.last.source, 'timeout');
      expect(log.last.seat, 0);
      final seat = actorOf(h).room.seats[0];
      expect(seat.timeouts, 1);
      expect(seat.control, SeatControl.human, reason: 'one timeout only');
      h.expectNoLeaks();
    });

    test('a human move resets the count; a later timeout is 1 again',
        () async {
      final (h, cs) = await timedRoom(seed: 22);
      final c = cs[0];
      await stepUntil(h, () => stateOf(h).turn == 0);
      h.clock.advance(timeoutNow(h));
      await h.idle();
      expect(actorOf(h).room.seats[0].timeouts, 1);
      await stepUntil(h, () => stateOf(h).turn == 0);
      final s = lastOf<StateMsg>(c);
      await c.send(ActionMsg(
          actionId: c.nextActionId(),
          expectedVersion: s.stateVersion,
          move: s.legal.first));
      expect(lastOf<ActionResult>(c).accepted, isTrue);
      expect(actorOf(h).room.seats[0].timeouts, 0);
      await stepUntil(h, () => stateOf(h).turn == 0);
      h.clock.advance(timeoutNow(h));
      await h.idle();
      expect(actorOf(h).room.seats[0].timeouts, 1);
      expect(actorOf(h).room.seats[0].away, isFalse);
      h.expectNoLeaks();
    });

    test('2 timeouts in a row: away + bot-controlled until reclaim, which '
        'applies at the trick boundary', () async {
      final (h, cs) = await timedRoom(seed: 23);
      final c = cs[0];
      final a = actorOf(h);
      await stepUntil(h, () => a.room.seats[0].control == SeatControl.bot);
      final seat = a.room.seats[0];
      expect(seat.away, isTrue);
      expect(seat.timeouts, 2);
      final log = await h.store.loadActions(a.roomId);
      expect(log.where((e) => e.source == 'timeout').length, 2);
      final room = lastOf<RoomMsg>(c).info;
      expect(room.seats[0].control, 'bot');
      expect(room.seats[0].away, isTrue);
      expect(lastOf<StateMsg>(c).seats[0].away, isTrue);

      // The bot plays the seat at bot pace; no timer, no legal moves.
      await stepUntil(h, () => stateOf(h).turn == 0);
      expect(policyOf(h).turnDeadlineMs(), isNull);
      expect(lastOf<StateMsg>(c).legal, isEmpty);
      final v = stateOf(h).stateVersion;
      await stepUntil(h, () => stateOf(h).stateVersion > v);
      final last = (await h.store.loadActions(a.roomId)).last;
      expect(last.actionId, 'bot-$v');
      expect(last.seat, 0);

      // Acting while bot-controlled is refused.
      final s = lastOf<StateMsg>(c);
      await c.send(ActionMsg(
          actionId: c.nextActionId(),
          expectedVersion: s.stateVersion,
          move: s.legal.isEmpty ? const PassMove() : s.legal.first));
      expect(lastOf<ActionResult>(c).accepted, isFalse);

      // Reclaim mid-trick: pending until the trick completes.
      await stepUntil(h, () => stateOf(h).currentTrick.isNotEmpty);
      await c.send(const ReclaimSeat(rid: 'back'));
      expect(a.room.seats[0].pendingReclaim, isTrue);
      expect(a.room.seats[0].control, SeatControl.bot);
      await stepUntil(h, () => a.room.seats[0].control == SeatControl.human);
      expect(stateOf(h).currentTrick, isEmpty, reason: 'trick boundary');
      expect(a.room.seats[0].away, isFalse);
      expect(a.room.seats[0].timeouts, 0);

      // Back to normal: the timer runs for the seat again.
      await stepUntil(h, () => stateOf(h).turn == 0);
      expect(policyOf(h).turnDeadlineMs(), isNotNull);
      expect(lastOf<StateMsg>(c).turnDeadline, isNotNull);
      h.expectNoLeaks();
    });

    test('race at the same tick: human move vs timeout, both orders',
        () async {
      for (final humanFirst in [true, false]) {
        final (h, cs) = await timedRoom(seed: 24);
        final c = cs[0];
        final a = actorOf(h);
        await stepUntil(h, () => stateOf(h).turn == 0);
        final v = stateOf(h).stateVersion;
        final st = lastOf<StateMsg>(c);
        final msg = ActionMsg(
            rid: 'race',
            actionId: c.nextActionId(),
            expectedVersion: v,
            move: st.legal.first);
        final commits = h.store.commitCount;
        final toDeadline =
            Duration(milliseconds: st.turnDeadline! - h.clock.nowMs());
        Future<void> human;
        if (humanFirst) {
          human = a.handle('u0', msg, c.outbox); // enqueued first
          h.clock.advance(toDeadline); // timer fires: timeout enqueued
        } else {
          h.clock.advance(toDeadline);
          human = a.handle('u0', msg, c.outbox);
        }
        await human;
        await h.idle();
        expect(h.store.commitCount, commits + 1,
            reason: 'exactly one commit for v+1 (humanFirst=$humanFirst)');
        expect(stateOf(h).stateVersion, v + 1);
        final log = await h.store.loadActions(a.roomId);
        expect(log.where((e) => e.stateVersion == v + 1).length, 1);
        final res = c.outbox
            .all<ActionResult>()
            .lastWhere((r) => r.actionId == msg.actionId);
        if (humanFirst) {
          expect(res.accepted, isTrue);
          expect(log.last.source, 'human');
          expect(a.room.seats[0].timeouts, 0);
        } else {
          expect(res.accepted, isFalse);
          expect(res.code, ErrorCode.staleVersion);
          expect(log.last.actionId, 'to-$v');
          expect(c.outbox.messages.last, isA<StateMsg>(),
              reason: 'a resync state follows the rejection');
        }
        h.expectNoLeaks();
      }
    });

    test('a re-fired timeout for an old version is dropped', () async {
      final (h, cs) = await timedRoom(seed: 25);
      await stepUntil(h, () => stateOf(h).turn == 0);
      final v = stateOf(h).stateVersion;
      h.clock.advance(timeoutNow(h));
      await h.idle();
      final commits = h.store.commitCount;
      await actorOf(h).timeoutMove(0, v); // stale
      expect(h.store.commitCount, commits);
      h.expectNoLeaks();
    });
  });

  group('pauses', () {
    test('no human connected: no timer, no move, no commit; the room '
        'closes as idle after 15 min', () async {
      final (h, cs) = await timedRoom(seed: 26);
      final c = cs[0];
      await stepUntil(h, () => stateOf(h).turn == 0);
      final a = actorOf(h);
      final roomId = a.roomId;
      await c.session.connectionClosed();
      await h.idle();
      expect(a.anyHumanConnected, isFalse);
      expect(policyOf(h).turnDeadlineMs(), isNull);
      final v = stateOf(h).stateVersion;
      final commits = h.store.commitCount;
      final decisions = h.bots.decisions;
      for (var i = 0; i < 14; i++) {
        h.clock.advance(const Duration(minutes: 1));
        await h.idle();
      }
      expect(stateOf(h).stateVersion, v);
      expect(h.store.commitCount, commits, reason: 'not even a takeover');
      expect(h.bots.decisions, decisions, reason: 'no bot ran');
      h.clock.advance(const Duration(minutes: 1));
      await h.idle();
      expect(h.registry.actors, isEmpty);
      final row = await h.store.loadRoom(roomId);
      expect(row!.status, 'closed');
      expect(row.snapshot['closeReason'], 'idle');
      h.expectNoLeaks();
    });

    test('reconnecting before the idle close: fresh turn timer, play '
        'resumes', () async {
      final (h, cs) = await timedRoom(seed: 27);
      final c = cs[0];
      await stepUntil(h, () => stateOf(h).turn == 0);
      final roomId = actorOf(h).roomId;
      await c.session.connectionClosed();
      h.clock.advance(const Duration(minutes: 10));
      await h.idle();
      final c2 = await reconnect(h, 'u0', roomId);
      await h.idle();
      final st = lastOf<StateMsg>(c2);
      expect(st.turnDeadline, h.clock.nowMs() + timeoutNow(h).inMilliseconds,
          reason: 'turn timer starts fresh');
      expect(policyOf(h).turnDeadlineMs(), st.turnDeadline);
      h.clock.advance(const Duration(minutes: 6));
      await h.idle();
      expect(h.registry.actors, hasLength(1), reason: 'idle close cancelled');
      h.expectNoLeaks();
    });

    test('idle humans: the match finishes through timeouts; '
        'deadlines match the phase and are null for bots and pauses',
        () async {
      final (h, cs) = await timedRoom(
          humans: 2,
          seed: 28,
          config: const ServerConfig(
            botDelay: Duration(milliseconds: 10),
            botJitter: Duration.zero,
            trickHold: Duration(milliseconds: 5),
            revealPause: Duration(milliseconds: 5),
            handPause: Duration(milliseconds: 100),
            awayAfterTimeouts: 1000, // never away: every human move times out
          ));
      final a = actorOf(h);
      await stepUntil(h, () => a.room.status == RoomStatus.lobby,
          maxSteps: 100000);
      expect(a.room.match!.state.phase, Phase.matchEnd);
      final log = await h.store.loadActions(a.roomId);
      final humanSeats = {0, 2};
      for (final e in log) {
        if (humanSeats.contains(e.seat)) {
          expect(e.source, 'timeout');
          expect(e.actionId, 'to-${e.stateVersion - 1}');
        } else {
          expect(e.source, 'bot');
        }
      }
      var trump = 0;
      for (final c in cs) {
        final seen = <int>{};
        for (final m in c.outbox.all<StateMsg>()) {
          final mine = m.turnSeat != null && humanSeats.contains(m.turnSeat);
          if (!mine || m.pauseUntil != null) {
            expect(m.turnDeadline, isNull);
            continue;
          }
          if (m.view.phase == Phase.matchEnd) continue;
          expect(m.turnDeadline, isNotNull);
          final phase = m.view.phase.name;
          final full = h.config.turnTimeoutFor(phase).inMilliseconds;
          final left = m.turnDeadline! - m.serverNow;
          expect(left, lessThanOrEqualTo(full));
          if (seen.add(m.stateVersion)) {
            expect(left, full, reason: 'first state of a turn: full time');
            if (phase == 'trumpSelect') trump++;
          }
        }
      }
      expect(trump, greaterThan(0), reason: 'saw a 45 s trump choice');
      h.expectNoLeaks();
    });

    test('1 idle human: away after 2 timeouts, bots finish the match',
        () async {
      final (h, cs) = await timedRoom(seed: 29);
      final a = actorOf(h);
      await stepUntil(h, () => a.room.status == RoomStatus.lobby,
          maxSteps: 100000);
      final log = await h.store.loadActions(a.roomId);
      expect(log.where((e) => e.source == 'timeout').length, 2);
      expect(log.length, a.room.match!.state.stateVersion);
      h.expectNoLeaks();
    });
  });
}
