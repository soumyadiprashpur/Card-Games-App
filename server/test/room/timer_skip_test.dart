// S3: Skip online (server.md §5.6, RULES.md §10).
import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/src/room/timer_policy.dart';
import 'package:cardgame_server/testing.dart';
import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

import '../support/harness.dart';

Future<(Harness, List<SimClient>)> skipRoom({int seed = 1}) async {
  final h = Harness(seed: seed, policyFactory: TimerPolicy.new);
  final cs = [
    await h.client('u0', name: 'Player0', playMoves: false),
    await h.client('u1', name: 'Player1', playMoves: false),
  ];
  final code = await createRoom(cs[0]);
  await cs[1].send(JoinRoom(code: code));
  await cs[1].send(const Ready(ready: true));
  await cs[0].send(const Start(rid: 'go'));
  return (h, cs);
}

RoomActor actorOf(Harness h) => h.registry.actors.single;
MatchState stateOf(Harness h) => actorOf(h).room.match!.state;

/// Humans play their first legal move at once; bots move on timers.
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

void main() {
  test('vote flow: status, a "no" resets, all yes → the hand is played out '
      'at once; votes reset at hand end; no away from skip moves', () async {
    final (h, cs) = await skipRoom(seed: 41);
    final a = actorOf(h);
    final s0 = a.room.seatOf('u0')!, s1 = a.room.seatOf('u1')!;
    await playUntil(h, cs, () => canSkip(h));
    final hand = stateOf(h).handNumber;

    // Skip offered: canSkip + empty votes, both humans needed.
    await cs[0].send(const SkipVote(accept: true));
    var st = lastOf<StateMsg>(cs[1]);
    expect(st.canSkip, isTrue);
    expect(st.skip, {'votes': [s0], 'needed': [s0, s1]..sort()});
    expect(lastOf<StateMsg>(cs[0]).skip!['votes'], [s0]);

    // A "no" clears every vote.
    await cs[1].send(const SkipVote(accept: false));
    expect(lastOf<StateMsg>(cs[0]).skip!['votes'], isEmpty);

    // Both yes: the run starts; nobody sends another action.
    final v0 = stateOf(h).stateVersion;
    await cs[0].send(const SkipVote(accept: true));
    await h.idle();
    expect(stateOf(h).handNumber, hand, reason: 'one vote is not enough');
    await cs[1].send(const SkipVote(accept: true));
    var steps = 0;
    while (stateOf(h).handNumber == hand) {
      await h.idle();
      if (stateOf(h).handNumber != hand) break;
      expect(h.clock.advanceToNextTimer(), isTrue);
      expect(++steps, lessThan(500));
    }
    await h.idle();
    final log = await h.store.loadActions(a.roomId);
    final run = log.where((e) => e.stateVersion > v0).toList();
    expect(run, isNotEmpty);
    for (final e in run.where((e) => e.seat == s0 || e.seat == s1)) {
      expect(e.source, 'timeout', reason: 'played by the server');
      expect(e.actionId, 'to-${e.stateVersion - 1}');
    }
    expect(run.where((e) => e.source == 'timeout'), isNotEmpty);
    // Skip moves never mark a seat away, and the counters are reset.
    expect(a.room.seats[s0].control, SeatControl.human);
    expect(a.room.seats[s1].control, SeatControl.human);
    expect(a.room.seats[s0].timeouts, 0);
    expect(a.room.seats[s1].timeouts, 0);
    expect(a.room.seats[s0].away, isFalse);
    // New hand: no votes, no skip offered.
    expect(policyVotes(a), isNull);
    st = lastOf<StateMsg>(cs[0]);
    expect(st.skip, isNull);
    expect(st.canSkip, isFalse);
    h.expectNoLeaks();
  });

  test('skipVote when Skip is not offered → bad_request', () async {
    final (h, cs) = await skipRoom(seed: 42);
    expect(canSkip(h), isFalse);
    await cs[0].send(const SkipVote(rid: 'sv', accept: true));
    final e = lastError(cs[0]);
    expect(e.code, ErrorCode.badRequest);
    expect(e.re, 'sv');
    h.expectNoLeaks();
  });

  test('a disconnected human is not needed; their vote is not waited for',
      () async {
    final (h, cs) = await skipRoom(seed: 43);
    final a = actorOf(h);
    final s0 = a.room.seatOf('u0')!;
    await playUntil(h, cs, () => canSkip(h));
    final hand = stateOf(h).handNumber;
    await cs[1].session.connectionClosed();
    await h.idle();
    await cs[0].send(const SkipVote(accept: true));
    expect(lastOf<StateMsg>(cs[0]).skip, {'votes': [s0], 'needed': [s0]});
    var steps = 0;
    while (stateOf(h).handNumber == hand) {
      expect(h.clock.advanceToNextTimer(), isTrue);
      await h.idle();
      expect(++steps, lessThan(500));
    }
    h.expectNoLeaks();
  });

  test('votes of the previous hand do not carry over', () async {
    final (h, cs) = await skipRoom(seed: 44);
    await playUntil(h, cs, () => canSkip(h));
    final hand = stateOf(h).handNumber;
    await cs[0].send(const SkipVote(accept: true));
    expect(policyVotes(actorOf(h)), isNotNull);
    // Finish the hand normally, then reach Skip in a later hand.
    await playUntil(h, cs, () => stateOf(h).handNumber > hand);
    expect(policyVotes(actorOf(h)), isNull);
    await playUntil(h, cs, () => canSkip(h));
    final st = actorOf(h).policy.skipStatus()!;
    expect(st['votes'], isEmpty);
    h.expectNoLeaks();
  });
}

/// The current votes, or null if Skip is not offered.
List<Object?>? policyVotes(RoomActor a) {
  final st = a.policy.skipStatus();
  if (st == null) return null;
  final v = st['votes'] as List;
  return v.isEmpty ? null : v;
}
