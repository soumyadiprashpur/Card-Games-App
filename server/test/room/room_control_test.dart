// RoomControl additions requested by S3: broadcastState (no commit), the
// Skip play-out primitive autoMove (MediumBot for every seat, unpaced, one
// state per trick), reclaimAtBoundary (hand-back inside the boundary
// commit), and RoomActor.stop (no work or commit after a shutdown).
import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/testing.dart';
import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

import '../support/harness.dart';

RoomActor actorOf(Harness h) => h.registry.actors.single;
MatchState stateOf(Harness h) => actorOf(h).room.match!.state;

Future<(Harness, List<SimClient>)> room2({
  required int seed,
  BotDifficulty d = BotDifficulty.easy,
  RoomPolicy Function()? policy,
  Bot Function(BotDifficulty)? botFor,
  bool playMoves = true,
}) async {
  final h = Harness(
      seed: seed,
      policyFactory: policy ?? TimerPolicy.new,
      botFor: botFor);
  final cs = [
    await h.client('u0', name: 'Player0', playMoves: playMoves),
    await h.client('u1', name: 'Player1', playMoves: playMoves),
  ];
  final code = await createRoom(cs[0], d: d);
  h.clock.advance(const Duration(milliseconds: 1));
  await cs[1].send(JoinRoom(code: code));
  await cs[1].send(const Ready(ready: true));
  await cs[0].send(const Start(rid: 'go'));
  return (h, cs);
}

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

/// Humans (that are connected and on turn) play their first legal move;
/// bots move on timers.
Future<void> playUntil(Harness h, List<SimClient> cs, bool Function() done,
    {int maxSteps = 20000}) async {
  for (var i = 0; i < maxSteps; i++) {
    await h.idle();
    if (done()) return;
    final s = stateOf(h);
    final a = actorOf(h);
    SimClient? onTurn;
    for (final c in cs) {
      final seat = a.room.seatOf(c.uid)!;
      if (s.turn == seat &&
          a.room.seats[seat].control == SeatControl.human &&
          !a.handPauseActive &&
          a.isConnected(seat)) {
        onTurn = c;
      }
    }
    if (onTurn != null) {
      final st = lastOf<StateMsg>(onTurn);
      if (st.stateVersion == s.stateVersion && st.legal.isNotEmpty) {
        await onTurn.send(ActionMsg(
            actionId: onTurn.nextActionId(),
            expectedVersion: st.stateVersion,
            move: st.legal.first));
        continue;
      }
    }
    if (!h.clock.advanceToNextTimer()) throw StateError('stuck');
  }
  throw StateError('condition not reached');
}

bool canSkip(Harness h) =>
    actorOf(h).room.status == RoomStatus.playing && Engine.canSkip(stateOf(h));

/// Records commits where [seat] went from bot to human control.
class SpyPolicy extends TimerPolicy {
  SpyPolicy(this.seatOf);
  final int? Function(Room r) seatOf;
  final List<CommitInfo> handBacks = [];

  @override
  void onCommitted(CommitInfo info) {
    final s = seatOf(info.next);
    if (s != null &&
        info.prev.seats[s].control == SeatControl.bot &&
        info.next.seats[s].control == SeatControl.human) {
      handBacks.add(info);
    }
    super.onCommitted(info);
  }
}

void main() {
  test('broadcastState: fresh state to everyone, no commit, no timeout reset',
      () async {
    final (h, cs) = await room2(seed: 51, playMoves: false);
    final a = actorOf(h);
    await h.idle();
    final commits = h.store.commitCount;
    final rev = a.revision;
    final before = [for (final c in cs) c.outbox.all<StateMsg>().length];
    await a.broadcastState();
    for (var i = 0; i < 2; i++) {
      final states = cs[i].outbox.all<StateMsg>().toList();
      expect(states.length, before[i] + 1);
      expect(states.last.events, isEmpty);
      expect(states.last.stateVersion, stateOf(h).stateVersion);
    }
    expect(h.store.commitCount, commits);
    expect(a.revision, rev);
    h.expectNoLeaks();
  });

  test('skip vote: votes shown via broadcastState (no commit); the run uses '
      'MediumBot for every seat, unpaced, one state per trick', () async {
    final asked = <BotDifficulty>[];
    final (h, cs) = await room2(
        seed: 41,
        d: BotDifficulty.hard,
        playMoves: false,
        botFor: (d) {
          asked.add(d);
          return fastTestBot(d);
        });
    final a = actorOf(h);
    await playUntil(h, cs, () => canSkip(h));
    final hand = stateOf(h).handNumber;
    final tricksLeft = 8 - stateOf(h).completedTricks.length;

    final commits = h.store.commitCount;
    await cs[0].send(const SkipVote(accept: true));
    await h.idle();
    expect(h.store.commitCount, commits, reason: 'a vote is not a commit');
    expect(lastOf<StateMsg>(cs[1]).skip!['votes'], [a.room.seatOf('u0')]);

    final v0 = stateOf(h).stateVersion;
    final now0 = h.clock.nowMs();
    final statesBefore = cs[0].outbox.all<StateMsg>().length;
    asked.clear();
    await cs[1].send(const SkipVote(accept: true));
    await h.idle(); // no fake time passes: the run is unpaced
    expect(h.clock.nowMs(), now0);
    expect(stateOf(h).handNumber, isNot(hand), reason: 'hand played out');

    final log = await h.store.loadActions(a.roomId);
    final run = log.where((e) => e.stateVersion > v0).toList();
    expect(run.length, greaterThanOrEqualTo(tricksLeft * 4 - 3));
    for (final e in run) {
      expect(e.atMs, now0);
      final human = a.room.seats[e.seat].isHuman;
      expect(e.source, human ? 'timeout' : 'bot');
      expect(e.actionId,
          human ? 'to-${e.stateVersion - 1}' : 'bot-${e.stateVersion - 1}');
    }
    // Every run decision used MediumBot (Easy), although the room is Hard.
    expect(asked, isNotEmpty);
    expect(asked.toSet(), {BotDifficulty.easy});

    // One state for the vote broadcast + one per trick (the last trick's
    // state is the hand-end state).
    final states = cs[0].outbox.all<StateMsg>().skip(statesBefore).toList();
    expect(states.length, lessThanOrEqualTo(tricksLeft + 1));
    final played = states
        .expand((s) => s.events)
        .where((e) => e.kind == EventKind.cardPlayed)
        .length;
    expect(played, run.where((e) => e.move['type'] == 'playCard').length,
        reason: 'no event lost by batching');
    expect(states.last.events.any((e) => e.kind == EventKind.handEnded),
        isTrue);
    // Run moves never count as timeouts.
    for (final s in a.room.seats.where((s) => s.isHuman)) {
      expect(s.timeouts, 0);
      expect(s.control, SeatControl.human);
    }
    h.expectNoLeaks();
  });

  test('autoMove: drops a stale version or a seat not on turn; '
      'countsAsTimeout controls the counter', () async {
    final (h, cs) = await room2(seed: 52, playMoves: false);
    final a = actorOf(h);
    await h.run(() {
      final s = stateOf(h);
      final t = s.turn;
      return t != null && a.room.seats[t].isHuman;
    }, only: const []);
    final s = stateOf(h);
    final t = s.turn!;
    final commits = h.store.commitCount;
    await a.autoMove(t, s.stateVersion - 1);
    await a.autoMove((t + 1) % 4, s.stateVersion);
    expect(h.store.commitCount, commits);
    await a.autoMove(t, s.stateVersion, countsAsTimeout: false);
    expect(stateOf(h).stateVersion, s.stateVersion + 1);
    expect(a.room.seats[t].timeouts, 0);
    final log = await h.store.loadActions(a.roomId);
    expect(log.last.actionId, 'to-${s.stateVersion}');
    expect(log.last.source, 'timeout');
    h.expectNoLeaks();
  });

  test('reclaimAtBoundary: hand-back happens inside the commit that '
      'completes the trick', () async {
    late SpyPolicy spy;
    final (h, cs) = await room2(
        seed: 31,
        policy: () => spy = SpyPolicy((r) => r.seatOf('u1')));
    final a = actorOf(h);
    final u1 = a.room.seatOf('u1')!;
    await h.run(() => stateOf(h).stateVersion >= 3);
    await cs[1].session.connectionClosed();
    await h.idle();
    // Past the grace: the bot takes u1's seat.
    final end = h.clock.nowMs() + 61000;
    while (a.room.seats[u1].control == SeatControl.human) {
      await h.idle();
      if (await cs[0].step()) continue;
      expect(h.clock.advanceToNextTimer(), isTrue);
      expect(h.clock.nowMs(), lessThanOrEqualTo(end));
    }
    // Reconnect mid-trick.
    await h.run(() => stateOf(h).currentTrick.isNotEmpty, only: [cs[0]]);
    final back = await reconnect(h, 'u1', a.roomId);
    await h.idle();
    expect(a.room.seats[u1].control, SeatControl.bot);
    expect(a.room.seats[u1].pendingReclaim, isTrue);
    spy.handBacks.clear();
    await h.run(() => a.room.seats[u1].control == SeatControl.human,
        only: [cs[0], back]);
    expect(spy.handBacks, hasLength(1));
    final hb = spy.handBacks.single;
    expect(hb.action, isNotNull, reason: 'the boundary action commit');
    expect(hb.next.match!.state.currentTrick, isEmpty);
    expect(hb.next.seats[u1].pendingReclaim, isFalse);
    // No bot move for u1 after the boundary.
    final log = await h.store.loadActions(a.roomId);
    final boundaryV = hb.next.match!.state.stateVersion;
    expect(
        log.where((e) =>
            e.seat == u1 && e.source == 'bot' && e.stateVersion > boundaryV),
        isEmpty);
    h.expectNoLeaks();
  });

  test('reclaimAtBoundary at a boundary applies at once; no-op for a '
      'human-controlled seat', () async {
    final (h, cs) = await room2(seed: 53, playMoves: false);
    final a = actorOf(h);
    final u1 = a.room.seatOf('u1')!;
    final commits = h.store.commitCount;
    await a.reclaimAtBoundary(u1);
    expect(h.store.commitCount, commits);
    await a.setSeatControl(u1, SeatControl.bot);
    expect(stateOf(h).currentTrick, isEmpty);
    await a.reclaimAtBoundary(u1);
    expect(a.room.seats[u1].control, SeatControl.human);
    expect(a.room.seats[u1].pendingReclaim, isFalse);
    h.expectNoLeaks();
  });

  test('stop(): no command, timer or bot result commits afterwards; the '
      'stored room stays open', () async {
    final (h, cs) = await room2(seed: 54);
    final a = actorOf(h);
    await h.run(() => stateOf(h).stateVersion >= 5);
    final s = stateOf(h);
    final commits = h.store.commitCount;
    a.stop();
    expect(a.isGone, isTrue);
    expect(h.registry.actors, isEmpty);
    await a.timeoutMove(s.turn!, s.stateVersion);
    await a.autoMove(s.turn!, s.stateVersion);
    await a.setSeatControl(0, SeatControl.bot);
    await a.reclaimAtBoundary(0);
    await a.closeRoom('idle');
    await a.broadcastState();
    h.clock.advance(const Duration(hours: 2)); // every timer that was armed
    await a.whenIdle();
    expect(h.store.commitCount, commits);
    final row = await h.store.loadRoom(a.roomId);
    expect(row!.status, 'playing');
    expect(h.clock.pendingTimers, 0, reason: 'all timers cancelled');
  });
}
