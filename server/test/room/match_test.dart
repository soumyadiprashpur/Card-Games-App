import 'dart:convert';
import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/testing.dart';
import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

import '../support/harness.dart';

/// Accepted, non-duplicate results this client received.
int acceptedOf(SimClient c) => c.outbox
    .all<ActionResult>()
    .where((r) => r.accepted && !r.duplicate)
    .length;

/// A started room: `clients[0]` hosts at seat 0, others join (auto-seat:
/// 2, 1, 3) and ready up; empty seats become bots.
Future<(Harness, List<SimClient>)> startedRoom({
  int humans = 1,
  int seed = 1,
  double resend = 0,
  bool playMoves = true,
  BotDifficulty d = BotDifficulty.easy,
  Bot Function(BotDifficulty)? botFor,
  ServerConfig config = ServerConfig.test,
}) async {
  final h = Harness(seed: seed, botFor: botFor, config: config);
  final cs = <SimClient>[];
  for (var i = 0; i < humans; i++) {
    cs.add(await h.client('u$i',
        name: 'Player$i', resend: resend, playMoves: playMoves));
  }
  final code = await createRoom(cs[0], d: d);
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
bool matchDone(Harness h) =>
    h.registry.actors.isNotEmpty && stateOf(h).phase == Phase.matchEnd;

/// Runs (with bots) until it is [c]'s turn.
Future<void> untilTurnOf(Harness h, SimClient c) async {
  final seat = actorOf(h).room.seatOf(c.uid)!;
  await h.run(() => stateOf(h).turn == seat);
}

ActionMsg actionFor(SimClient c,
    {String? id, int? version, Move? move, String? rid}) {
  final s = lastOf<StateMsg>(c);
  return ActionMsg(
    rid: rid,
    actionId: id ?? c.nextActionId(),
    expectedVersion: version ?? s.stateVersion,
    move: move ?? s.legal.first,
  );
}

void main() {
  group('full matches through the actor', () {
    test('1 human + 3 bots to matchEnd, then a rematch', () async {
      final (h, cs) = await startedRoom(humans: 1, seed: 3);
      await h.run(() => matchDone(h));
      final a = actorOf(h);
      final s = stateOf(h);
      expect(a.room.status, RoomStatus.lobby, reason: 'post-match lobby');
      expect(a.room.teamWins[s.winnerTeam!], 1);
      expect(a.room.teamWins.reduce((x, y) => x + y), 1);
      final log = await h.store.loadActions(a.roomId);
      expect(log.length, s.stateVersion,
          reason: 'one logged action per version');
      expect([for (final e in log) e.stateVersion],
          [for (var v = 1; v <= s.stateVersion; v++) v]);
      expect(log.where((e) => e.source == 'human').length, acceptedOf(cs[0]));
      expect(
          log
              .where((e) => e.source == 'bot')
              .every((e) => e.actionId == 'bot-${e.stateVersion - 1}'),
          isTrue);
      final ended = cs[0].outbox.all<StateMsg>().last;
      expect(ended.events.map((e) => e.kind), contains(EventKind.matchEnded));
      expect(ended.legal, isEmpty);
      expect(lastOf<RoomMsg>(cs[0]).info.teamWins, a.room.teamWins);

      // Rematch: fresh seed, dealer rotated, versions restart, dedupe cleared.
      final firstDealer = a.room.match!.firstDealer;
      await cs[0].send(const Start());
      expect(a.room.matchNo, 2);
      expect(a.room.match!.firstDealer, (firstDealer + 1) % 4);
      expect(stateOf(h).stateVersion, 0);
      expect(a.room.dedupe.every((d) => d.isEmpty), isTrue);
      await h.run(() => matchDone(h));
      expect(a.room.teamWins.reduce((x, y) => x + y), 2);
      h.expectNoLeaks();
    });

    test('after matchEnded, ready is a rematch vote (the host too)', () async {
      final (h, cs) = await startedRoom(humans: 2, seed: 4);
      final a = actorOf(h);
      await h.run(() => matchDone(h));
      expect(a.room.status, RoomStatus.lobby);
      final hostSeat = a.room.hostSeat!;
      final other = cs.firstWhere((c) => c.uid != a.room.hostUid);
      final otherSeat = a.room.seatOf(other.uid)!;
      for (final c in cs) {
        final info = lastOf<RoomMsg>(c).info;
        expect(info.seats[hostSeat].ready, isFalse,
            reason: 'the result stays up until the host votes');
        expect(info.seats[otherSeat].ready, isFalse);
      }
      // A vote shows to everyone; the host's vote too.
      await other.send(const Ready(ready: true));
      expect(lastOf<RoomMsg>(cs[0]).info.seats[otherSeat].ready, isTrue);
      final host = cs.firstWhere((c) => c.uid == a.room.hostUid);
      expect(lastOf<RoomMsg>(host).info.seats[hostSeat].ready, isFalse);
      await host.send(const Ready(ready: true));
      expect(lastOf<RoomMsg>(other).info.seats[hostSeat].ready, isTrue);
      // The host may start once the others voted.
      await host.send(const Start(rid: 'again'));
      expect(a.room.status, RoomStatus.playing);
      expect(a.room.matchNo, 2);
      h.expectNoLeaks();
    });

    test('4 humans with duplicate sends: nothing applied twice', () async {
      final (h, cs) = await startedRoom(humans: 4, seed: 11, resend: 0.25);
      await h.run(() => matchDone(h));
      final a = actorOf(h);
      final log = await h.store.loadActions(a.roomId);
      expect(log.length, stateOf(h).stateVersion);
      expect(log.every((e) => e.source == 'human'), isTrue);
      final keys = {for (final e in log) '${e.seat}:${e.actionId}'};
      expect(keys.length, log.length, reason: 'each actionId applied once');
      final dups = cs.fold<int>(0, (n, c) => n + c.duplicates);
      expect(dups, greaterThan(0));
      expect(cs.fold<int>(0, (n, c) => n + acceptedOf(c)), log.length);
      h.expectNoLeaks();
    });

    test('2 humans + 2 hard-difficulty bots; one human leaves mid-match',
        () async {
      final (h, cs) =
          await startedRoom(humans: 2, seed: 5, d: BotDifficulty.hard);
      await h.run(() => stateOf(h).stateVersion >= 40);
      final leaverSeat = actorOf(h).room.seatOf('u1')!;
      await cs[1].send(const Leave(rid: 'l'));
      expect(lastOf<Left>(cs[1]).re, 'l');
      final seat = actorOf(h).room.seats[leaverSeat];
      expect(seat.leftMatch, isTrue);
      expect(seat.control, SeatControl.bot);
      expect(await h.registry.roomIdForUid('u1'), isNull);
      await h.run(() => matchDone(h), only: [cs[0]]);
      expect(actorOf(h).room.seats[leaverSeat].isEmpty, isTrue,
          reason: 'a left seat empties after the match');
      h.expectNoLeaks();
    });

    test('real HardBot is wired for Hard rooms', () async {
      expect(defaultBotFor(BotDifficulty.hard), isA<HardBot>());
      expect(defaultBotFor(BotDifficulty.easy), isA<MediumBot>());
      final (h, _) = await startedRoom(
          humans: 1, seed: 2, d: BotDifficulty.hard, botFor: defaultBotFor);
      await h.run(() => stateOf(h).stateVersion >= 25);
      expect(h.bots.decisions, greaterThan(10));
      h.expectNoLeaks();
    });
  });

  group('idempotency and rejections', () {
    test('duplicate actionId returns the original result, no second commit',
        () async {
      final (h, cs) = await startedRoom(humans: 1, seed: 4, playMoves: false);
      final c = cs[0];
      await untilTurnOf(h, c);
      final msg = actionFor(c, id: 'same-id-0001', rid: 'r1');
      await c.send(msg);
      final first = lastOf<ActionResult>(c);
      expect(first.accepted, isTrue);
      expect(first.duplicate, isFalse);
      expect(first.re, 'r1');
      final commits = h.store.commitCount;
      final version = stateOf(h).stateVersion;
      c.outbox.clear();
      await c.send(ActionMsg(
          rid: 'r2',
          actionId: msg.actionId,
          expectedVersion: msg.expectedVersion,
          move: msg.move));
      final dup = lastOf<ActionResult>(c);
      expect(dup.accepted, isTrue);
      expect(dup.duplicate, isTrue);
      expect(dup.re, 'r2');
      expect(h.store.commitCount, commits);
      expect(stateOf(h).stateVersion, version);
      expect(c.outbox.messages.last, isA<StateMsg>(),
          reason: 'fresh state follows');

      // A rejected id also returns its original outcome.
      await c.send(ActionMsg(
          actionId: 'bad-move-001',
          expectedVersion: stateOf(h).stateVersion,
          move: const ClaimPairMove()));
      final r1 = lastOf<ActionResult>(c);
      expect(r1.accepted, isFalse);
      expect(r1.code, isNotNull);
      await c.send(ActionMsg(
          actionId: 'bad-move-001',
          expectedVersion: stateOf(h).stateVersion,
          move: const ClaimPairMove()));
      final r2 = lastOf<ActionResult>(c);
      expect(r2.duplicate, isTrue);
      expect(r2.code, r1.code);
      expect(h.store.commitCount, commits);
      h.expectNoLeaks();
    });

    test('dedupe survives a reload from the store (new registry)', () async {
      final (h, cs) = await startedRoom(humans: 1, seed: 6, playMoves: false);
      final c = cs[0];
      await untilTurnOf(h, c);
      final msg = actionFor(c, id: 'persist-0001');
      await c.send(msg);
      expect(lastOf<ActionResult>(c).accepted, isTrue);
      final roomId = actorOf(h).roomId;
      final commits = h.store.commitCount;

      final reg2 = RoomRegistry(
          store: h.store,
          bots: h.bots,
          clock: h.clock,
          config: h.config,
          ids: IdGenerator(Random(99)));
      final c2 = SimClient(
          uid: 'u0',
          name: 'Player0',
          registry: reg2,
          clock: h.clock,
          rng: Random(1));
      await c2.hello(roomId: roomId);
      expect(lastOf<Welcome>(c2).roomId, roomId);
      expect(lastOf<StateMsg>(c2).stateVersion, msg.expectedVersion + 1);
      await c2.send(msg);
      final dup = lastOf<ActionResult>(c2);
      expect(dup.accepted, isTrue);
      expect(dup.duplicate, isTrue);
      expect(h.store.commitCount, commits);
    });

    test('stale expectedVersion → stale_version + resync, no commit', () async {
      final (h, cs) = await startedRoom(humans: 1, seed: 7, playMoves: false);
      final c = cs[0];
      await untilTurnOf(h, c);
      final v = stateOf(h).stateVersion;
      final commits = h.store.commitCount;
      for (final bad in [v + 3, if (v > 0) v - 1]) {
        final msg = actionFor(c, version: bad);
        c.outbox.clear();
        await c.send(msg);
        final r = lastOf<ActionResult>(c);
        expect(r.accepted, isFalse);
        expect(r.code, ErrorCode.staleVersion);
        expect(r.stateVersion, v);
        expect(c.outbox.messages.last, isA<StateMsg>());
        expect((c.outbox.messages.last as StateMsg).stateVersion, v);
      }
      expect(h.store.commitCount, commits);
    });

    test('not_your_turn; the seat comes from the connection, not the message',
        () async {
      final (h, cs) = await startedRoom(humans: 1, seed: 8, playMoves: false);
      final c = cs[0];
      await untilTurnOf(h, c);
      await c.send(actionFor(c));
      expect(lastOf<ActionResult>(c).accepted, isTrue);
      final s = stateOf(h);
      expect(s.turn, isNot(0), reason: 'a bot is on turn now');
      final commits = h.store.commitCount;
      final legalForBot = Engine.legalActions(s, s.turn!).first;
      // Claim to be the bot's seat: the field is ignored, seat 0 is used.
      await c.session.handleFrame(jsonEncode({
        't': 'action',
        'actionId': 'spoof-seat-1',
        'expectedVersion': s.stateVersion,
        'move': legalForBot.toJson(),
        'seat': s.turn,
      }));
      expect(lastOf<ActionResult>(c).code, ErrorCode.notYourTurn);
      expect(h.store.commitCount, commits);
      expect(stateOf(h).stateVersion, s.stateVersion);
    });

    test('illegal_move, not_in_room, match_over', () async {
      final (h, cs) = await startedRoom(humans: 1, seed: 9, playMoves: false);
      final c = cs[0];
      await untilTurnOf(h, c);
      final notMine = Card.fullDeck
          .firstWhere((x) => !lastOf<StateMsg>(c).view.myHand.contains(x));
      await c.send(actionFor(c, move: PlayCardMove(notMine)));
      expect(lastOf<ActionResult>(c).code, ErrorCode.illegalMove);

      final stranger = await h.client('stranger');
      await stranger.send(actionFor(c, id: 'stranger-01'));
      expect(lastError(stranger).code, ErrorCode.notInRoom);

      c.playMoves = true;
      await h.run(() => matchDone(h));
      await c.send(ActionMsg(
          actionId: 'too-late-01',
          expectedVersion: stateOf(h).stateVersion,
          move: const PassMove()));
      expect(lastOf<ActionResult>(c).code, ErrorCode.matchOver);
      h.expectNoLeaks();
    });

    test('seat_bot_controlled, then reclaimSeat at a trick boundary', () async {
      final (h, cs) = await startedRoom(humans: 1, seed: 10, playMoves: false);
      final c = cs[0];
      await untilTurnOf(h, c);
      final a = actorOf(h);
      await a.setSeatControl(0, SeatControl.bot);
      expect(lastOf<RoomMsg>(c).info.seats[0].control, 'bot');
      expect(lastOf<StateMsg>(c).legal, isEmpty);
      await c.send(actionFor(c, move: const PassMove()));
      expect(lastOf<ActionResult>(c).code, ErrorCode.seatBotControlled);
      // The bot now plays seat 0; let a few moves happen.
      final v = stateOf(h).stateVersion;
      await h.run(() => stateOf(h).stateVersion >= v + 3);
      await c.send(const ReclaimSeat(rid: 'rc'));
      final trickEmpty = stateOf(h).currentTrick.isEmpty;
      if (trickEmpty) {
        expect(a.room.seats[0].control, SeatControl.human);
      } else {
        expect(a.room.seats[0].pendingReclaim, isTrue);
        await h.run(() => a.room.seats[0].control == SeatControl.human);
        expect(stateOf(h).currentTrick, isEmpty);
      }
      expect(lastOf<RoomMsg>(c).info.seats[0].control, 'human');
      h.expectNoLeaks();
    });
  });

  group('commits', () {
    test(
        'transient store failures: retried, then storage_unavailable; '
        'the same actionId succeeds later', () async {
      final (h, cs) = await startedRoom(humans: 1, seed: 12, playMoves: false);
      final c = cs[0];
      await untilTurnOf(h, c);
      final v = stateOf(h).stateVersion;
      final msg = actionFor(c, id: 'flaky-00001');
      h.store.failNextCommits(h.config.commitAttempts);
      await c.send(msg);
      final r = lastOf<ActionResult>(c);
      expect(r.accepted, isFalse);
      expect(r.code, ErrorCode.storageUnavailable);
      expect(r.retryable, isTrue);
      expect(stateOf(h).stateVersion, v, reason: 'state unchanged');
      h.store.failNextCommits(h.config.commitAttempts - 1); // recovers in time
      await c.send(msg);
      final ok = lastOf<ActionResult>(c);
      expect(ok.accepted, isTrue);
      expect(ok.duplicate, isFalse);
      expect(stateOf(h).stateVersion, v + 1);
    });

    test('a revision conflict evicts the room: room_moved + close 4001',
        () async {
      final (h, cs) = await startedRoom(humans: 1, seed: 13, playMoves: false);
      final c = cs[0];
      await untilTurnOf(h, c);
      h.store.failNextCommits(1, conflict: true);
      await c.send(actionFor(c));
      expect(c.outbox.all<ErrorMsg>().last.code, ErrorCode.roomMoved);
      expect(c.outbox.closeCode, CloseCodes.roomMoved);
      expect(h.registry.openRoomCount, 0);
    });
  });

  group('pacing and gates', () {
    test('hand-end pause holds bots until every connected human acks',
        () async {
      // Find a seed where a bot is on turn right after hand 1.
      for (var seed = 1; seed < 40; seed++) {
        final (h, cs) = await startedRoom(humans: 1, seed: seed);
        final c = cs[0];
        c.autoAck = false;
        await h.run(() => stateOf(h).handNumber >= 2);
        final a = actorOf(h);
        if (stateOf(h).turn == 0) continue;
        expect(a.handPauseActive, isTrue);
        final st = lastOf<StateMsg>(c);
        expect(st.pauseUntil, isNotNull);
        expect(st.events.map((e) => e.kind), contains(EventKind.handEnded));
        expect(st.handAck!.hand, stateOf(h).handNumber - 1);
        expect(st.handAck!.acked, isEmpty);
        expect(st.handAck!.needed, [0]);
        expect(st.turnDeadline, isNull);
        expect(st.turnLimitMs, isNull);
        final v = stateOf(h).stateVersion;
        h.clock.advance(h.config.botDelay * 3); // < handPause
        await h.idle();
        expect(stateOf(h).stateVersion, v,
            reason: 'bots wait during the pause');
        await c.send(HandAck(handNumber: stateOf(h).handNumber - 1));
        expect(a.handPauseActive, isFalse);
        expect(lastOf<StateMsg>(c).pauseUntil, isNull);
        h.clock.advance(h.config.botDelay * 3);
        await h.idle();
        expect(stateOf(h).stateVersion, greaterThan(v), reason: 'bots resume');
        return;
      }
      fail('no suitable seed');
    });

    test('hand-end pause: each ack re-sends the state with the ack count',
        () async {
      final (h, cs) = await startedRoom(humans: 2, seed: 5);
      for (final c in cs) {
        c.autoAck = false;
      }
      await h.run(() => stateOf(h).handNumber >= 2);
      final a = actorOf(h);
      expect(a.handPauseActive, isTrue);
      final hand = stateOf(h).handNumber - 1;
      final seats = [for (final c in cs) a.room.seatOf(c.uid)!];
      final v = stateOf(h).stateVersion;
      final before = cs[1].outbox.all<StateMsg>().length;
      await cs[0].send(HandAck(handNumber: hand));
      expect(a.handPauseActive, isTrue);
      final st = lastOf<StateMsg>(cs[1]);
      expect(cs[1].outbox.all<StateMsg>().length, before + 1);
      expect(st.stateVersion, v, reason: 'no commit, same version');
      expect(st.events, isEmpty);
      expect(st.handAck!.hand, hand);
      expect(st.handAck!.acked, [seats[0]]);
      expect(st.handAck!.needed, [...seats]..sort());
      // A second ack from the same seat changes nothing.
      await cs[0].send(HandAck(handNumber: hand));
      expect(cs[1].outbox.all<StateMsg>().length, before + 1);
      // A disconnect during the pause: the count shrinks for the others.
      await cs[1].session.connectionClosed();
      await h.idle();
      expect(a.handPauseActive, isFalse,
          reason: 'everyone still connected has acked');
      expect(lastOf<StateMsg>(cs[0]).handAck, isNull);
      expect(lastOf<StateMsg>(cs[0]).pauseUntil, isNull);
      h.expectNoLeaks();
    });

    test('hand-end pause also ends by itself after handPause', () async {
      final (h, cs) = await startedRoom(humans: 1, seed: 2);
      cs[0].autoAck = false;
      await h.run(() => stateOf(h).handNumber >= 2);
      final a = actorOf(h);
      expect(a.handPauseActive, isTrue);
      h.clock.advance(h.config.handPause);
      await h.idle();
      expect(a.handPauseActive, isFalse);
    });

    test('bots never move while no human is connected', () async {
      final (h, cs) = await startedRoom(humans: 1, seed: 14);
      final c = cs[0];
      await h.run(() => stateOf(h).stateVersion >= 5);
      final roomId = actorOf(h).roomId;
      await c.session.connectionClosed();
      final v = stateOf(h).stateVersion;
      for (var i = 0; i < 50; i++) {
        h.clock.advance(const Duration(seconds: 1));
        await h.idle();
      }
      expect(stateOf(h).stateVersion, v);
      expect(actorOf(h).anyHumanConnected, isFalse);
      // Reconnect: everything resumes.
      final c2 = SimClient(
          uid: 'u0',
          name: 'Player0',
          registry: h.registry,
          clock: h.clock,
          rng: Random(5));
      h.attachAuditor(c2.outbox, 'u0');
      await c2.hello(roomId: roomId);
      expect(actorOf(h).anyHumanConnected, isTrue);
      await h.run(() => stateOf(h).stateVersion > v + 5, only: [c2]);
    });

    test('timeoutMove plays for a human with to-<v>; stale ones are dropped',
        () async {
      final (h, cs) = await startedRoom(humans: 1, seed: 15, playMoves: false);
      final c = cs[0];
      await untilTurnOf(h, c);
      final a = actorOf(h);
      final v = stateOf(h).stateVersion;
      await a.timeoutMove(0, v);
      expect(stateOf(h).stateVersion, v + 1);
      final log = await h.store.loadActions(a.roomId);
      expect(log.last.actionId, 'to-$v');
      expect(log.last.source, 'timeout');
      expect(a.room.seats[0].timeouts, 1);
      final commits = h.store.commitCount;
      await a.timeoutMove(0, v); // re-fired timer: no double apply
      expect(h.store.commitCount, commits);
    });

    test('human move and timeout at the same tick: exactly one commit',
        () async {
      for (final humanFirst in [true, false]) {
        final (h, cs) =
            await startedRoom(humans: 1, seed: 16, playMoves: false);
        final c = cs[0];
        await untilTurnOf(h, c);
        final a = actorOf(h);
        final v = stateOf(h).stateVersion;
        final commits = h.store.commitCount;
        final msg = actionFor(c, id: 'race-00001');
        // Both enqueued synchronously, in the given order, at one instant.
        final futures = humanFirst
            ? [a.handle('u0', msg, c.outbox), a.timeoutMove(0, v)]
            : [a.timeoutMove(0, v), a.handle('u0', msg, c.outbox)];
        await Future.wait(futures);
        expect(h.store.commitCount, commits + 1);
        expect(stateOf(h).stateVersion, v + 1);
        final r = lastOf<ActionResult>(c);
        if (humanFirst) {
          expect(r.accepted, isTrue);
        } else {
          expect(r.code, ErrorCode.staleVersion);
        }
      }
    });
  });

  test('deterministic: same seeds give byte-identical transcripts', () async {
    Future<(String, String)> runOnce() async {
      final (h, cs) = await startedRoom(humans: 2, seed: 21, resend: 0.1);
      await h.run(() => matchDone(h));
      final log = await h.store.loadActions(actorOf(h).roomId);
      return (
        jsonEncode([for (final c in cs) c.outbox.wire]),
        jsonEncode([for (final e in log) e.toJson()]),
      );
    }

    final r1 = await runOnce();
    final r2 = await runOnce();
    expect(r1.$1, r2.$1);
    expect(r1.$2, r2.$2);
  });
}
