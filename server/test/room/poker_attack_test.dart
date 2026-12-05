// Attack tests for poker rooms: bad bots, the hand pause, restarts at every
// stage, validation, privacy of newcomers, disconnects and big bot tables.
// Fake clock and fixed seeds only.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/testing.dart';
import 'package:poker_engine/poker_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';
import 'poker_room_test.dart'
    show pokerActor, pstate, pokerRoom, matchFinished, reconnect, createPoker;

/// A bot that always answers a raise of 1 chip (never legal).
class IllegalPokerBot extends PokerBot {
  const IllegalPokerBot();
  @override
  PokerMove choose(PokerSeatView view, PokerLegalActions legal, PokerRng rng) =>
      const RaiseMove(1);
}

/// A bot that crashes.
class ThrowingPokerBot extends PokerBot {
  const ThrowingPokerBot();
  @override
  PokerMove choose(PokerSeatView view, PokerLegalActions legal, PokerRng rng) =>
      throw StateError('bot crashed');
}

Future<(Harness, List<SimClient>)> badBotRoom(PokerBot bot) async {
  final h = Harness(seed: 3, pokerBotFor: (_) => bot);
  final a = await h.client('u0', playMoves: true);
  await createPoker(a, seats: 3);
  await a.send(const Start(rid: 'go'));
  return (h, [a]);
}

Map<String, Object?> wireOf(ServerMsg m) =>
    (jsonDecode(jsonEncode(m.toJson())) as Map).cast<String, Object?>();

void main() {
  group('bots never stall a room', () {
    for (final (name, bot) in [
      ('an illegal move', const IllegalPokerBot()),
      ('an exception', const ThrowingPokerBot()),
    ]) {
      test('a bot answering with $name: the seat checks or folds instead',
          () async {
        final (h, cs) = await badBotRoom(bot);
        // Must not throw "Simulation stuck".
        await h.run(() => matchFinished(h) || pstate(h).handNumber >= 4);
        expect(pstate(h).handNumber, greaterThanOrEqualTo(4),
            reason: 'the match keeps going');
        final log = await h.store.loadActions(pokerActor(h).roomId);
        final botMoves = log.where((x) => x.source == 'bot').toList();
        expect(botMoves, isNotEmpty);
        for (final x in botMoves) {
          expect(PokerMove.fromJson(x.move),
              anyOf(const CheckMove(), const FoldMove()));
        }
        expect(cs, isNotEmpty);
        h.expectNoLeaks();
      });
    }
  });

  group('hand pause', () {
    test('acting during the pause counts as the ack and can end it', () async {
      // Heads-up: u0 vs u1. After a hand, the human on turn in the new hand
      // acts (it has seen the result); once the other human acks, every
      // connected human has acked and the pause ends.
      final (h, cs) =
          await pokerRoom(humans: 2, seats: 3, playMoves: false, seed: 13);
      for (final c in cs) {
        c.autoAck = false;
      }
      final a = pokerActor(h);
      // Fold until a hand ends with a human on turn in the next hand.
      var n = 0;
      while (true) {
        await h.idle();
        if (a.handPauseActive) {
          final t = pstate(h).turn;
          if (t != null && a.room.seats[t].isHuman) break;
          // Let the pause run out by timer; bots move on.
          h.clock.advance(ServerConfig.test.pokerHandPause);
          await h.idle();
          continue;
        }
        final t = pstate(h).turn!;
        if (a.room.seats[t].isHuman) {
          await cs[t].send(PokerActionMsg(
              actionId: 'fold-${n++}-xx',
              expectedVersion: pstate(h).stateVersion,
              move: PokerEngine.legalActions(pstate(h), t).canFold
                  ? const FoldMove()
                  : const CheckMove()));
        } else {
          expect(h.clock.advanceToNextTimer(), isTrue);
        }
        expect(n, lessThan(200));
      }
      final t = pstate(h).turn!;
      final other = 1 - t;
      final hand = lastOf<PokerStateMsg>(cs[0]).handAck!.hand;
      final legal = PokerEngine.legalActions(pstate(h), t);
      await cs[t].send(PokerActionMsg(
          actionId: 'inpause-001',
          expectedVersion: pstate(h).stateVersion,
          move: legal.canCheck ? const CheckMove() : const CallMove()));
      expect(lastOf<ActionResult>(cs[t]).accepted, isTrue);
      expect(a.handPauseActive, isTrue, reason: '$other has not acked');
      expect(lastOf<PokerStateMsg>(cs[other]).handAck!.acked, [t]);
      await cs[other].send(HandAck(handNumber: hand));
      expect(a.handPauseActive, isFalse);

      // Next pause: the other human acks first, then the human on turn acts.
      // The pause must end with that action (everyone has acked).
      n = 0;
      while (true) {
        await h.idle();
        if (a.handPauseActive) {
          final t2 = pstate(h).turn;
          if (t2 != null && a.room.seats[t2].isHuman) break;
          h.clock.advance(ServerConfig.test.pokerHandPause);
          await h.idle();
          continue;
        }
        if (matchFinished(h)) {
          markTestSkipped('match ended');
          return;
        }
        final t2 = pstate(h).turn!;
        if (a.room.seats[t2].isHuman) {
          await cs[t2].send(PokerActionMsg(
              actionId: 'fold2-${n++}-xx',
              expectedVersion: pstate(h).stateVersion,
              move: PokerEngine.legalActions(pstate(h), t2).canFold
                  ? const FoldMove()
                  : const CheckMove()));
        } else {
          expect(h.clock.advanceToNextTimer(), isTrue);
        }
        expect(n, lessThan(200));
      }
      final t2 = pstate(h).turn!;
      final hand2 = lastOf<PokerStateMsg>(cs[0]).handAck!.hand;
      await cs[1 - t2].send(HandAck(handNumber: hand2));
      expect(a.handPauseActive, isTrue);
      final legal2 = PokerEngine.legalActions(pstate(h), t2);
      await cs[t2].send(PokerActionMsg(
          actionId: 'inpause-002',
          expectedVersion: pstate(h).stateVersion,
          move: legal2.canCheck ? const CheckMove() : const CallMove()));
      expect(lastOf<ActionResult>(cs[t2]).accepted, isTrue);
      if (pstate(h).recentHandResults.isEmpty) {
        expect(a.handPauseActive, isFalse,
            reason: 'every connected human has acked (one by acting)');
        expect(lastOf<PokerStateMsg>(cs[0]).pauseUntil, isNull);
      }
      h.expectNoLeaks();
    });

    test('everyone disconnecting during the pause: no bot moves, idle close',
        () async {
      final (h, cs) =
          await pokerRoom(humans: 2, seats: 6, timers: true, seed: 17);
      for (final c in cs) {
        c.autoAck = false;
      }
      final a = pokerActor(h);
      await h.run(() => a.handPauseActive);
      final v = pstate(h).stateVersion;
      for (final c in cs) {
        await c.session.connectionClosed();
      }
      h.clients.clear();
      await h.idle();
      expect(a.anyHumanConnected, isFalse);
      // Time passes: grace and pauses run out, but nothing is played.
      h.clock.advance(const Duration(seconds: 120));
      await h.idle();
      expect(pstate(h).stateVersion, v, reason: 'paused room');
      h.clock.advance(ServerConfig.test.roomIdleClose);
      await h.idle();
      expect(a.isGone, isTrue);
      expect(a.room.status, RoomStatus.closed);
      h.expectNoLeaks();
    });
  });

  group('timers', () {
    test('a timeout whose commit fails is retried (the turn never hangs)',
        () async {
      final (h, cs) = await pokerRoom(
          humans: 2, seats: 2, playMoves: false, timers: true, seed: 2);
      final a = pokerActor(h);
      final s0 = pstate(h);
      final t = s0.turn!;
      h.store.failNextCommits(h.config.commitAttempts);
      h.clock.advance(const Duration(seconds: 30));
      await h.idle();
      expect(pstate(h).stateVersion, s0.stateVersion, reason: 'not saved');
      // A new deadline is announced and the timeout is tried again.
      final st = lastOf<PokerStateMsg>(cs[t]);
      expect(st.turnDeadline, isNotNull);
      expect(st.turnDeadline!, greaterThan(h.clock.nowMs()));
      h.clock.advance(const Duration(seconds: 30));
      await h.idle();
      expect(pstate(h).stateVersion, s0.stateVersion + 1);
      final log = await h.store.loadActions(a.roomId);
      expect(log.last.actionId, 'to-${s0.stateVersion}');
      expect(a.room.seats[t].timeouts, 1);
      h.expectNoLeaks();
    });

    test('a timeout racing a disconnect takeover: exactly one move', () async {
      final (h, cs) = await pokerRoom(
          humans: 2, seats: 2, playMoves: false, timers: true, seed: 2);
      final a = pokerActor(h);
      final s0 = pstate(h);
      final t = s0.turn!;
      // The player on turn drops 30 s before its turn would time out, so
      // the 60 s grace and a later turn deadline fall due together.
      await cs[t].session.connectionClosed();
      h.clients.remove(cs[t]);
      await h.run(
          () => a.room.seats[t].control == SeatControl.bot || matchFinished(h));
      await h.idle();
      final log = await h.store.loadActions(a.roomId);
      final versions = [for (final x in log) x.stateVersion];
      expect(versions.toSet().length, versions.length,
          reason: 'one commit per version');
      h.expectNoLeaks();
    });
  });

  group('concurrency', () {
    test('the host leaves mid-hand: new host, a bot plays the seat to the end',
        () async {
      final (h, cs) = await pokerRoom(humans: 3, seats: 5, seed: 23);
      final a = pokerActor(h);
      await h.run(() => pstate(h).stateVersion >= 3);
      await cs[0].send(const Leave(rid: 'bye'));
      expect(lastOf<Left>(cs[0]), isNotNull);
      expect(a.room.hostUid, isNot('u0'));
      expect(lastOf<HostChanged>(cs[1]).reason, 'left');
      expect(a.room.seats[0].control, SeatControl.bot);
      expect(a.room.seats[0].leftMatch, isTrue);
      h.clients.remove(cs[0]);
      final before = cs[0].outbox.messages.length;
      await h.run(() => matchFinished(h));
      expect(cs[0].outbox.messages.length, before,
          reason: 'the leaver gets nothing more');
      expect(a.room.seats[0].isEmpty, isTrue, reason: 'seat freed at the end');
      // The new host can start a rematch.
      final host = cs.firstWhere((c) => c.uid == a.room.hostUid);
      for (final c in cs.skip(1)) {
        if (c != host) await c.send(const Ready(ready: true));
      }
      await host.send(const Start(rid: 'again'));
      expect(a.room.status, RoomStatus.playing);
      h.expectNoLeaks();
    });

    test('everyone leaves mid-hand: the room closes', () async {
      final (h, cs) = await pokerRoom(humans: 2, seats: 4, seed: 24);
      final a = pokerActor(h);
      await h.run(() => pstate(h).stateVersion >= 2);
      await cs[0].send(const Leave());
      await cs[1].send(const Leave());
      await h.idle();
      expect(a.isGone, isTrue);
      expect(a.room.closeReason, 'empty');
      h.expectNoLeaks();
    });

    test('setSeats racing joins and sits: consistent seats, no errors leak',
        () async {
      final h = Harness(seed: 9);
      final host = await h.client('host');
      final code = await createPoker(host, seats: 10);
      final others = [for (var i = 0; i < 4; i++) await h.client('j$i')];
      // Fire everything without awaiting in between.
      final fs = <Future<void>>[
        others[0].send(JoinRoom(code: code, seat: 9)),
        host.send(const SetSeats(rid: 's3', seats: 3)),
        others[1].send(JoinRoom(code: code)),
        others[2].send(JoinRoom(code: code)),
        others[3].send(JoinRoom(code: code, seat: 7)),
        others[0].send(const Sit(seat: 8)),
        host.send(const SetSeats(rid: 's2', seats: 2)),
      ];
      await Future.wait(fs);
      await h.idle();
      final r = pokerActor(h).room;
      expect(r.seats.length, r.seatCount);
      expect(r.dedupe.length, r.seatCount);
      final humans = r.seats.where((x) => x.isHuman).length;
      expect(humans, lessThanOrEqualTo(r.seatCount));
      // Every seated player's latest room message agrees with the room.
      for (final c in [host, ...others]) {
        final seat = r.seatOf(c.uid);
        if (seat == null) continue;
        expect(lastOf<RoomMsg>(c).info.seatCount, r.seatCount);
      }
      // A start right after still works.
      for (final c in others) {
        if (r.seatOf(c.uid) != null) await c.send(const Ready(ready: true));
      }
      await host.send(const Start(rid: 'go'));
      expect(pokerActor(h).room.status, RoomStatus.playing);
      expect(pstate(h).config.seats, pokerActor(h).room.seatCount);
      await h.run(() => matchFinished(h));
      h.expectNoLeaks();
    });
  });

  group('validation', () {
    test('bad amounts, busted/left seats, wrong game messages', () async {
      final (h, cs) =
          await pokerRoom(humans: 2, seats: 2, playMoves: false, seed: 5);
      final s = pstate(h);
      final t = s.turn!;
      Future<ErrorMsg?> frame(SimClient c, Map<String, Object?> j) async {
        final before = c.outbox.messages.length;
        await c.session.handleFrame(jsonEncode(j));
        final fresh = c.outbox.messages.skip(before).whereType<ErrorMsg>();
        return fresh.isEmpty ? null : fresh.last;
      }

      Map<String, Object?> act(Object? move) => {
            't': 'pokerAction',
            'actionId': 'abcdefgh-${move.hashCode}',
            'expectedVersion': s.stateVersion,
            'move': move,
          };
      for (final move in [
        {'type': 'raise', 'amountTo': -40},
        {'type': 'raise', 'amountTo': 40.5},
        {'type': 'raise', 'amountTo': 40.0},
        {'type': 'raise', 'amountTo': '40'},
        {'type': 'raise', 'amountTo': 1 << 50},
        {'type': 'bet'},
        {'type': 7},
        'fold',
        [1, 2],
      ]) {
        final e = await frame(cs[t], act(move));
        expect(e?.code, ErrorCode.badRequest, reason: '$move');
      }
      // Huge integer literal beyond 64 bits.
      final before = cs[t].outbox.messages.length;
      await cs[t].session.handleFrame('{"t":"pokerAction","actionId":'
          '"abcdefgh-huge","expectedVersion":${s.stateVersion},'
          '"move":{"type":"raise","amountTo":123456789012345678901234567890}}');
      expect(cs[t].outbox.messages.skip(before).whereType<ErrorMsg>().last.code,
          ErrorCode.badRequest);
      // Over the stack (legal range max): illegal_move.
      await cs[t].send(PokerActionMsg(
          actionId: 'overstack-1',
          expectedVersion: s.stateVersion,
          move: RaiseMove(s.stacks[t] + s.committed[t] + 1)));
      expect(lastOf<ActionResult>(cs[t]).code, ErrorCode.illegalMove);
      expect(pstate(h).stateVersion, s.stateVersion);
      // A 29 move in a poker room.
      final e = await frame(cs[t], {
        't': 'action',
        'actionId': 'abcdefgh-29',
        'expectedVersion': s.stateVersion,
        'move': {'type': 'pass'},
      });
      expect(e?.code, ErrorCode.badRequest);
      await cs[t].send(const SkipVote(accept: true));
      expect(lastError(cs[t]).code, ErrorCode.badRequest);
      // Lobby commands during a hand.
      await cs[0].send(const SetSeats(seats: 3));
      expect(lastError(cs[0]).code, ErrorCode.roomInProgress);
      await cs[0].send(Kick(playerId: pokerActor(h).room.seats[1].playerId!));
      expect(lastError(cs[0]).code, ErrorCode.roomInProgress);
      // A player who left mid-match is not in the room any more.
      await cs[1 - t].send(const Leave());
      await cs[1 - t].send(PokerActionMsg(
          actionId: 'left-00001',
          expectedVersion: pstate(h).stateVersion,
          move: const FoldMove()));
      expect(lastError(cs[1 - t]).code, ErrorCode.notInRoom);
      expect(pstate(h).stateVersion, s.stateVersion);
      h.expectNoLeaks();
    });

    test('a pokerAction in a 29 room is bad_request', () async {
      final h = Harness();
      final a = await h.client('alice');
      await createRoom(a);
      await a.send(const PokerActionMsg(
          actionId: 'abcdefgh', expectedVersion: 0, move: FoldMove()));
      expect(lastError(a).code, ErrorCode.badRequest);
      await a.send(const SetSeats(seats: 4));
      expect(lastError(a).code, ErrorCode.badRequest);
    });

    test('a duplicate actionId with another move is not applied', () async {
      final (h, cs) =
          await pokerRoom(humans: 2, seats: 2, playMoves: false, seed: 5);
      final s = pstate(h);
      final t = s.turn!;
      await cs[t].send(PokerActionMsg(
          actionId: 'same-id-01',
          expectedVersion: s.stateVersion,
          move: const CallMove()));
      final v1 = pstate(h).stateVersion;
      final t2 = pstate(h).turn;
      if (t2 == t) {
        await cs[t].send(PokerActionMsg(
            actionId: 'same-id-01',
            expectedVersion: v1,
            move: const FoldMove()));
        final r = lastOf<ActionResult>(cs[t]);
        expect(r.duplicate, isTrue);
        expect(pstate(h).stateVersion, v1);
      }
      // A different seat may reuse the id (dedupe is per seat).
      if (t2 != null && t2 != t && cs.length > t2) {
        await cs[t2].send(PokerActionMsg(
            actionId: 'same-id-01',
            expectedVersion: v1,
            move: PokerEngine.legalActions(pstate(h), t2).canCheck
                ? const CheckMove()
                : const CallMove()));
        expect(lastOf<ActionResult>(cs[t2]).duplicate, isFalse);
        expect(lastOf<ActionResult>(cs[t2]).accepted, isTrue);
      }
      h.expectNoLeaks();
    });
  });

  group('privacy', () {
    test('a newcomer in the post-match lobby sees no private card', () async {
      final (h, cs) = await pokerRoom(humans: 2, seats: 4, seed: 31);
      await h.run(() => matchFinished(h));
      final a = pokerActor(h);
      final s = pstate(h);
      final public = <String>{
        for (final c in s.board) c.code,
        for (final r in [
          if (s.lastHandResult != null) s.lastHandResult!,
          ...s.recentHandResults
        ])
          for (final sh in r.shown)
            for (final c in sh.cards) c.code,
      };
      // A bot seat becomes free; a newcomer takes it and reconnects.
      final bot = a.room.seats.indexWhere((x) => x.isBot);
      await cs[0].send(Kick(playerId: a.room.seats[bot].playerId!));
      final n = await h.client('newbie');
      await n.send(JoinRoom(code: a.room.code, seat: bot));
      expect(a.room.seatOf('newbie'), bot);
      final again = await reconnect(h, 'newbie', a.roomId);
      final st = lastOf<PokerStateMsg>(again);
      final cards = <String>{};
      void walk(Object? v) {
        if (v is Map) v.values.forEach(walk);
        if (v is List) v.forEach(walk);
        if (v is String && RegExp(r'^[2-9TJQKA][SHDC]$').hasMatch(v)) {
          cards.add(v);
        }
      }

      walk(wireOf(st));
      expect(cards.difference(public), isEmpty);
      h.expectNoLeaks();
    });
  });

  group('persistence', () {
    late Directory dir;
    late String path;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('poker_attack');
      path = '${dir.path}/rooms.db';
    });
    tearDown(() async {
      try {
        await dir.delete(recursive: true);
      } on FileSystemException {
        // Windows may hold the file briefly.
      }
    });

    /// Runs [body] with a SQLite registry; [restart] reopens everything.
    Future<void> withSqlite(Future<void> Function(_Env env) body) async {
      final env = _Env(path);
      try {
        await body(env);
      } finally {
        await env.store.close();
      }
    }

    test('restart in the lobby (10 seats) then start', () async {
      await withSqlite((env) async {
        var cs = [env.client('u0', 1), env.client('u1', 2)];
        for (final c in cs) {
          await c.hello();
        }
        final code = await createPoker(cs[0], seats: 6);
        await cs[0].send(const SetSeats(seats: 10));
        await cs[1].send(JoinRoom(code: code, seat: 9));
        await cs[1].send(const Ready(ready: true));
        final roomId = env.registry.actors.single.roomId;
        await env.restart();
        cs = [env.client('u0', 3), env.client('u1', 4)];
        for (final c in cs) {
          await c.hello(roomId: roomId);
        }
        final info = cs[1].outbox.last<RoomMsg>()!.info;
        expect(info.seatCount, 10);
        expect(info.youSeat, 9);
        await cs[1].send(const Ready(ready: true));
        await cs[0].send(const Start(rid: 'go'));
        expect(cs[0].outbox.last<RoomMsg>()!.info.status, 'playing');
        await env.run(cs, () => env.actor.room.status == RoomStatus.lobby);
        expect(env.actor.room.poker!.state.phase, PokerPhase.matchEnd);
        expect(env.auditor.violations, isEmpty);
      });
    });

    test('restart in the post-match lobby: results re-sent, rematch works',
        () async {
      await withSqlite((env) async {
        var cs = [env.client('u0', 1), env.client('u1', 2)];
        for (final c in cs) {
          await c.hello();
        }
        final code = await createPoker(cs[0], seats: 3);
        await cs[1].send(JoinRoom(code: code));
        await cs[1].send(const Ready(ready: true));
        await cs[0].send(const Start());
        final roomId = env.registry.actors.single.roomId;
        await env.run(cs, () => env.actor.room.status == RoomStatus.lobby);
        final fin = env.actor.room.poker!.state.toJson();
        final winner = env.actor.room.poker!.state.winner!;
        await env.restart();
        expect(env.actor.room.status, RoomStatus.lobby);
        expect(env.actor.room.poker!.state.toJson(), fin);
        expect(env.actor.room.seats[winner].wins, 1);
        cs = [env.client('u0', 3), env.client('u1', 4)];
        for (final c in cs) {
          await c.hello(roomId: roomId);
          final st = c.outbox.last<PokerStateMsg>()!;
          expect(st.view.phase, PokerPhase.matchEnd);
          expect(st.view.winner, winner);
          expect(st.legal.isEmpty, isTrue);
        }
        await cs[1].send(const Ready(ready: true));
        await cs[0].send(const Start());
        expect(env.actor.room.status, RoomStatus.playing);
        expect(env.actor.room.matchNo, 2);
        expect(env.actor.room.poker!.state.stateVersion, 0);
        expect(env.auditor.violations, isEmpty);
      });
    });

    test('restart during the hand pause keeps the pause', () async {
      await withSqlite((env) async {
        var cs = [env.client('u0', 1), env.client('u1', 2)];
        for (final c in cs) {
          await c.hello();
          c.autoAck = false;
        }
        final code = await createPoker(cs[0], seats: 4);
        await cs[1].send(JoinRoom(code: code));
        await cs[1].send(const Ready(ready: true));
        await cs[0].send(const Start());
        final roomId = env.registry.actors.single.roomId;
        await env.run(cs, () => env.actor.handPauseActive);
        final v = env.actor.room.poker!.state.stateVersion;
        final until = cs[0].outbox.last<PokerStateMsg>()!.pauseUntil!;
        // Crash 30 ms into the 100 ms pause; the new server starts at once.
        env.clock.advance(const Duration(milliseconds: 30));
        await env.restart(sameTime: true);
        expect(env.actor.handPauseActive, isTrue,
            reason: 'the pause survives the restart');
        cs = [env.client('u0', 3), env.client('u1', 4)];
        for (final c in cs) {
          c.autoAck = false;
          await c.hello(roomId: roomId);
          final st = c.outbox.last<PokerStateMsg>()!;
          expect(st.stateVersion, v);
          expect(st.pauseUntil, until);
          expect(st.handAck, isNotNull);
        }
        // Bots still wait for the pause.
        env.clock.advance(const Duration(milliseconds: 20));
        await env.idle();
        expect(env.actor.room.poker!.state.stateVersion, v);
        // Both ack: the pause ends and play resumes.
        final hand = cs[0].outbox.last<PokerStateMsg>()!.handAck!.hand;
        for (final c in cs) {
          await c.send(HandAck(handNumber: hand));
        }
        expect(env.actor.handPauseActive, isFalse);
        expect(env.auditor.violations, isEmpty);
      });
    });

    test('a restart long after the pause has no pause', () async {
      await withSqlite((env) async {
        var cs = [env.client('u0', 1), env.client('u1', 2)];
        for (final c in cs) {
          await c.hello();
          c.autoAck = false;
        }
        final code = await createPoker(cs[0], seats: 4);
        await cs[1].send(JoinRoom(code: code));
        await cs[1].send(const Ready(ready: true));
        await cs[0].send(const Start());
        await env.run(cs, () => env.actor.handPauseActive);
        await env.restart();
        expect(env.actor.handPauseActive, isFalse);
      });
    });

    test('29 snapshots are unchanged by the poker fields', () async {
      final h = Harness();
      final a = await h.client('alice');
      final code = await createRoom(a);
      final b = await h.client('bob');
      await b.send(JoinRoom(code: code));
      await b.send(const Ready(ready: true));
      await a.send(const Start());
      final row = await h.store.loadRoom(h.registry.actors.single.roomId);
      expect(row!.snapshot.keys.toSet(), {
        'format', 'roomId', 'code', 'status', 'hostUid', 'seats', //
        'botDifficulty', 'match', 'matchNo', 'dedupe', 'teamWins',
        'bannedUids', 'nextPlayerNo', 'createdAtMs', 'updatedAtMs',
        'closeReason',
      });
      for (final s in row.snapshot['seats'] as List) {
        expect((s as Map).containsKey('wins'), isFalse);
      }
    });
  });

  group('big bot tables', () {
    test('1 human + 9 Hard bots (10 seats) run to the end, then a rematch',
        () async {
      final (h, cs) = await pokerRoom(
          humans: 1, seats: 10, timers: true, seed: 41, d: BotDifficulty.hard);
      final steps = await h.run(() => matchFinished(h));
      expect(pstate(h).winner, isNotNull);
      // Every step moved the match on (no busy loop of empty wake-ups).
      final log = await h.store.loadActions(pokerActor(h).roomId);
      expect(steps, lessThan(log.length * 4 + 100));
      await cs[0].send(const Start(rid: 'again'));
      expect(pokerActor(h).room.matchNo, 2);
      h.expectNoLeaks();
    });

    test('the only human busts and drops: the room stops, then closes idle',
        () async {
      final (h, cs) = await pokerRoom(
          humans: 1, seats: 10, timers: true, seed: 43, playMoves: false);
      final a = pokerActor(h);
      // u0 shoves every time it may until it busts.
      var n = 0;
      while (!pstate(h).busted[0] && !matchFinished(h)) {
        await h.idle();
        final st = lastOf<PokerStateMsg>(cs[0]);
        if (!st.legal.isEmpty && st.stateVersion == pstate(h).stateVersion) {
          await cs[0].send(PokerActionMsg(
              actionId: 'shove-${n++}-x',
              expectedVersion: st.stateVersion,
              move: const AllInMove()));
        } else {
          expect(h.clock.advanceToNextTimer(), isTrue);
        }
      }
      if (matchFinished(h)) {
        markTestSkipped('u0 won');
        return;
      }
      // Busted but connected: the bots keep playing (no stall).
      final v = pstate(h).stateVersion;
      await h.run(() => pstate(h).stateVersion > v + 10 || matchFinished(h));
      // u0 drops: nothing more is played; the room closes when idle.
      await cs[0].session.connectionClosed();
      h.clients.clear();
      await h.idle();
      final v2 = pstate(h).stateVersion;
      PokerState ps() => a.room.poker!.state;
      var timers = 0;
      while (!a.isGone && h.clock.advanceToNextTimer()) {
        await h.idle();
        expect(++timers, lessThan(50), reason: 'no timer loop');
      }
      expect(a.isGone, isTrue);
      expect(a.room.closeReason, 'idle');
      expect(ps().stateVersion, v2, reason: 'nothing played offline');
      h.expectNoLeaks();
    });
  });
}

/// A SQLite-backed registry that can be "restarted" (store closed and
/// reopened, actors rebuilt from the file).
class _Env {
  _Env(this.path) {
    store = SqliteRoomStore.open(path);
    registry = _newRegistry(11);
  }

  final String path;
  FakeClock clock = FakeClock();
  late SqliteRoomStore store;
  late RoomRegistry registry;
  final PrivacyAuditor auditor = PrivacyAuditor();
  var _seed = 11;

  RoomRegistry _newRegistry(int seed) => RoomRegistry(
        store: store,
        bots:
            InlineBotRunner(botFor: fastTestBot, pokerBotFor: fastTestPokerBot),
        clock: clock,
        config: ServerConfig.test,
        ids: IdGenerator(Random(seed)),
        policyFactory: TimerPolicy.new,
      );

  PokerRoomActor get actor => registry.actors.single as PokerRoomActor;

  SimClient client(String uid, int tag) {
    final c = SimClient(
        uid: uid,
        name: 'P$uid',
        registry: registry,
        clock: clock,
        rng: Random(tag));
    final reg = registry;
    c.outbox.onSend = (msg, wire) {
      RoomActor? a;
      for (final x in reg.actors) {
        if (x.room.seatOf(uid) != null) a = x;
      }
      a == null
          ? auditor.checkDetached(uid, msg, wire)
          : auditor.check(a, uid, msg, wire);
    };
    return c;
  }

  Future<void> idle() async {
    for (final a in registry.actors.toList()) {
      await a.whenIdle();
    }
  }

  Future<void> run(List<SimClient> cs, bool Function() done) => drive(
      clock: clock, actors: () => registry.actors, clients: cs, done: done);

  /// Crash and restart: memory is gone; the file is reopened. Unless
  /// [sameTime], the new server's clock starts 5 s later.
  Future<void> restart({bool sameTime = false}) async {
    registry.stopAll();
    await store.close();
    clock = FakeClock(startMs: clock.nowMs() + (sameTime ? 0 : 5000));
    store = SqliteRoomStore.open(path);
    registry = _newRegistry(++_seed * 31);
    expect(await registry.loadActiveRooms(), 1);
  }
}
