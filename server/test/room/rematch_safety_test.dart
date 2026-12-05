// Follow-ups of the poker audit, for both games: a timeout whose commit
// fails is retried (29), a repeated reclaimSeat writes nothing, a move from
// a previous match never applies in the next one, and a rematch's first bot
// move has no left-over street delay. Fake clock and fixed seeds only.
import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/testing.dart';
import 'package:engine_29/engine_29.dart';
import 'package:poker_engine/poker_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import 'poker_room_test.dart' show pokerActor, pstate, pokerRoom, matchFinished;

RoomActor actorOf(Harness h) => h.registry.actors.single;
MatchState stateOf(Harness h) => actorOf(h).room.match!.state;

/// A 29 room: [humans] humans (the rest bots), timers on, started.
Future<(Harness, List<SimClient>)> room29(
    {int humans = 1, int seed = 1, bool playMoves = false}) async {
  final h = Harness(seed: seed, policyFactory: TimerPolicy.new);
  final cs = <SimClient>[];
  for (var i = 0; i < humans; i++) {
    cs.add(await h.client('u$i', playMoves: playMoves));
  }
  final code = await createRoom(cs[0]);
  for (final c in cs.skip(1)) {
    await c.send(JoinRoom(code: code));
    await c.send(const Ready(ready: true));
  }
  await cs[0].send(const Start(rid: 'go'));
  return (h, cs);
}

void main() {
  test('29: a timeout whose commit fails is retried (the turn never hangs)',
      () async {
    final (h, cs) = await room29(seed: 3);
    final a = actorOf(h);
    // Let bots play until the human (seat 0) is on turn with a deadline.
    for (var i = 0; i < 200; i++) {
      await h.idle();
      final s = stateOf(h);
      if (s.turn == 0 && lastOf<StateMsg>(cs[0]).turnDeadline != null) break;
      expect(h.clock.advanceToNextTimer(), isTrue);
    }
    final s0 = stateOf(h);
    expect(s0.turn, 0);
    final deadline = lastOf<StateMsg>(cs[0]).turnDeadline!;
    h.store.failNextCommits(h.config.commitAttempts);
    h.clock.advance(Duration(milliseconds: deadline - h.clock.nowMs()));
    await h.idle();
    expect(stateOf(h).stateVersion, s0.stateVersion, reason: 'not saved');
    final st = lastOf<StateMsg>(cs[0]);
    expect(st.turnDeadline, isNotNull);
    expect(st.turnDeadline!, greaterThan(h.clock.nowMs()),
        reason: 'a new deadline is announced');
    h.clock.advance(Duration(milliseconds: st.turnDeadline! - h.clock.nowMs()));
    await h.idle();
    expect(stateOf(h).stateVersion, greaterThan(s0.stateVersion));
    final log = await h.store.loadActions(a.roomId);
    expect(log.any((x) => x.actionId == 'to-${s0.stateVersion}'), isTrue);
    h.expectNoLeaks();
  });

  test('a repeated reclaimSeat while the hand-back is pending writes nothing',
      () async {
    final (h, cs) = await pokerRoom(
        humans: 2, seats: 3, playMoves: false, timers: true, seed: 4);
    final a = pokerActor(h);
    expect(a.handPauseActive, isFalse);
    await a.setSeatControl(1, SeatControl.bot, away: true);
    await h.idle();
    expect(a.room.seats[1].control, SeatControl.bot);
    await cs[1].send(const ReclaimSeat(rid: 'r1'));
    expect(a.room.seats[1].pendingReclaim, isTrue, reason: 'mid-hand');
    final commits = h.store.commitCount;
    for (var i = 0; i < 5; i++) {
      await cs[1].send(ReclaimSeat(rid: 'again$i'));
      final r = lastOf<RoomMsg>(cs[1]);
      expect(r.re, 'again$i', reason: 'still answered');
    }
    expect(h.store.commitCount, commits, reason: 'no store write per repeat');
    expect(a.room.seats[1].pendingReclaim, isTrue);
    h.expectNoLeaks();
  });

  group('a move from a previous match never applies in the next one', () {
    test('poker: an accepted move resent after a rematch', () async {
      var checked = 0;
      for (var seed = 1; seed <= 30 && checked < 2; seed++) {
        final (h, cs) =
            await pokerRoom(humans: 2, seats: 2, playMoves: false, seed: seed);
        final a = pokerActor(h);
        final t = pstate(h).turn!;
        final x = PokerActionMsg(
            actionId: 'old-match-move-$seed',
            expectedVersion: 0,
            move: const CallMove());
        await cs[t].send(x);
        expect(lastOf<ActionResult>(cs[t]).accepted, isTrue);
        for (final c in cs) {
          c.playMoves = true;
        }
        await h.run(() => matchFinished(h));
        await cs[1].send(const Ready(ready: true));
        await cs[0].send(const Start(rid: 'again'));
        expect(a.room.matchNo, 2);
        // Only a rematch where the same seat is first to act at version 0
        // can show the bug.
        if (pstate(h).turn != t) continue;
        checked++;
        final commits = h.store.commitCount;
        await cs[t].send(x); // the resend of the old match's move
        final r = lastOf<ActionResult>(cs[t]);
        expect(r.accepted, isFalse, reason: 'seed $seed');
        expect(r.code, ErrorCode.matchOver);
        expect(pstate(h).stateVersion, 0);
        expect(h.store.commitCount, commits);
        h.expectNoLeaks();
      }
      expect(checked, greaterThan(0), reason: 'no seed hit the case');
    });

    test('poker: a move delayed through the lobby (never applied)', () async {
      var checked = 0;
      for (var seed = 1; seed <= 30 && checked < 1; seed++) {
        final (h, cs) =
            await pokerRoom(humans: 2, seats: 2, playMoves: true, seed: seed);
        await h.run(() => matchFinished(h));
        // Arrives in the post-match lobby: match_over.
        const late = PokerActionMsg(
            actionId: 'late-move-0001', expectedVersion: 0, move: CallMove());
        await cs[0].send(late);
        expect(lastOf<ActionResult>(cs[0]).code, ErrorCode.matchOver);
        await cs[1].send(const Ready(ready: true));
        await cs[0].send(const Start(rid: 'again'));
        if (pstate(h).turn != 0) continue;
        checked++;
        for (final c in cs) {
          c.playMoves = false;
        }
        await cs[0].send(late); // resent in the new match
        expect(lastOf<ActionResult>(cs[0]).code, ErrorCode.matchOver);
        expect(pstate(h).stateVersion, 0);
      }
      expect(checked, 1);
    });

    test('29: an accepted move resent after a rematch', () async {
      final h = Harness(seed: 5);
      final cs = [
        for (var i = 0; i < 4; i++) await h.client('u$i', playMoves: true)
      ];
      final code = await createRoom(cs[0]);
      for (final c in cs.skip(1)) {
        await c.send(JoinRoom(code: code));
        await c.send(const Ready(ready: true));
      }
      await cs[0].send(const Start());
      final a = actorOf(h);
      await h
          .run(() => a.room.status == RoomStatus.lobby && a.room.matchNo == 1);
      final old = [
        for (final x in await h.store.loadActions(a.roomId))
          if (x.matchNo == 1 && x.source == 'human') x
      ];
      for (final c in cs.skip(1)) {
        await c.send(const Ready(ready: true));
      }
      await cs[0].send(const Start());
      // Play the rematch until some accepted move of match 1 (same seat,
      // same expected version) would be legal again.
      CommittedAction? hit() {
        final s = stateOf(h);
        if (s.turn == null || a.room.status != RoomStatus.playing) return null;
        for (final x in old) {
          if (x.stateVersion - 1 == s.stateVersion &&
              x.seat == s.turn &&
              Engine.legalActions(s, s.turn!).contains(Move.fromJson(x.move))) {
            return x;
          }
        }
        return null;
      }

      await h.run(() =>
          hit() != null ||
          (a.room.status == RoomStatus.lobby && a.room.matchNo == 2));
      final x = hit();
      expect(x, isNotNull, reason: 'the rematch never hit the case');
      final me = cs.firstWhere((c) => a.room.seatOf(c.uid) == x!.seat);
      final v = stateOf(h).stateVersion;
      final commits = h.store.commitCount;
      await me.send(ActionMsg(
          actionId: x!.actionId,
          expectedVersion: x.stateVersion - 1,
          move: Move.fromJson(x.move)));
      final r = lastOf<ActionResult>(me);
      expect(r.accepted, isFalse);
      expect(r.code, ErrorCode.matchOver);
      expect(stateOf(h).stateVersion, v);
      expect(h.store.commitCount, commits);
      h.expectNoLeaks();
    });
  });

  test('poker rematch: no state of the last match is left for bot pacing',
      () async {
    final (h, cs) = await pokerRoom(humans: 2, seats: 4, seed: 7);
    await h.run(() => matchFinished(h));
    final a = pokerActor(h);
    expect(a.lastPrevPokerState, isNotNull);
    await cs[1].send(const Ready(ready: true));
    await cs[0].send(const Start(rid: 'again'));
    expect(a.room.matchNo, 2);
    expect(a.lastPrevPokerState, isNull);
    expect(a.lastPokerAction, isNull);
    h.expectNoLeaks();
  });
}
