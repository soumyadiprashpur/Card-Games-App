// Poker rooms: protocol additions, lobby (seat count, bots), full matches
// (2..10 seats), idempotency, stale moves, timers (timeout check/fold, away,
// races), disconnect takeover + reclaim at the hand boundary, host
// migration, busted players as spectators, the hand pause, restart from
// SQLite, and the privacy scan over every poker message.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/testing.dart';
import 'package:engine_29/engine_29.dart' show Move;
import 'package:poker_engine/poker_engine.dart';
import 'package:test/test.dart';

import '../support/harness.dart';

// ------------------------------------------------------------- helpers

PokerRoomActor pokerActor(Harness h) =>
    h.registry.actors.single as PokerRoomActor;
PokerState pstate(Harness h) => pokerActor(h).room.poker!.state;

Future<String> createPoker(SimClient host,
    {int? seats, BotDifficulty d = BotDifficulty.easy, int? seat}) async {
  await host.send(CreateRoom(
      rid: 'c',
      botDifficulty: d,
      game: GameKind.poker,
      seats: seats,
      seat: seat));
  final room = host.outbox.last<RoomMsg>();
  expect(room, isNotNull, reason: 'createRoom should answer with room');
  return room!.info.code;
}

/// [humans] players in a [seats]-seat poker room (the rest bots), started.
Future<(Harness, List<SimClient>)> pokerRoom({
  int humans = 2,
  int seats = 4,
  int seed = 1,
  bool playMoves = true,
  bool start = true,
  double resend = 0,
  bool timers = false,
  FakeClock? clock,
  InMemoryRoomStore? store,
  BotDifficulty d = BotDifficulty.easy,
}) async {
  final h = Harness(
      seed: seed,
      clock: clock,
      store: store,
      policyFactory: timers ? TimerPolicy.new : null);
  final cs = <SimClient>[];
  for (var i = 0; i < humans; i++) {
    cs.add(await h.client('u$i',
        name: 'Player$i', playMoves: playMoves, resend: resend));
  }
  final code = await createPoker(cs[0], seats: seats, d: d);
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

bool matchFinished(Harness h, {int matchNo = 1}) {
  final r = pokerActor(h).room;
  return r.status == RoomStatus.lobby &&
      r.matchNo >= matchNo &&
      r.poker?.state.phase == PokerPhase.matchEnd;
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

/// Lets the hand pause run out and the next timers fire, one by one, until
/// [done] or no timer is left.
Future<void> advanceUntil(Harness h, bool Function() done,
    {int max = 200}) async {
  for (var i = 0; i < max && !done(); i++) {
    await h.idle();
    if (done()) return;
    if (!h.clock.advanceToNextTimer()) break;
    await h.idle();
  }
}

void main() {
  group('protocol: game type and seats', () {
    test('an old client\'s createRoom (no game field) makes a 29 room',
        () async {
      final h = Harness();
      final a = await h.client('alice');
      await a.session.handleFrame(
          '{"t":"createRoom","rid":"c","botDifficulty":"easy"}');
      final info = lastOf<RoomMsg>(a).info;
      expect(info.game, '29');
      expect(info.seatCount, 4);
      expect(info.seats, hasLength(4));
      expect(h.registry.actors.single, isNot(isA<PokerRoomActor>()));
      expect(h.registry.actors.single.room.game, GameKind.twentyNine);
      // The stored 29 snapshot has no poker keys (unchanged format).
      final row = await h.store.loadRoom(info.roomId);
      expect(row!.snapshot.containsKey('game'), isFalse);
      expect(row.snapshot.containsKey('poker'), isFalse);
      // The wire form of a 29 createRoom is unchanged.
      expect(const CreateRoom(botDifficulty: BotDifficulty.easy).toJson(),
          {'t': 'createRoom', 'botDifficulty': 'easy'});
    });

    test('poker create: default 6 seats, 2..10 allowed, host seat', () async {
      final h = Harness();
      final a = await h.client('alice');
      await createPoker(a);
      var info = lastOf<RoomMsg>(a).info;
      expect(info.game, 'poker');
      expect(info.seatCount, defaultPokerSeats);
      expect(info.seats, hasLength(defaultPokerSeats));
      expect(h.registry.actors.single, isA<PokerRoomActor>());
      await a.send(const Leave());
      await createPoker(a, seats: PokerConfig.maxSeats, seat: 9);
      info = lastOf<RoomMsg>(a).info;
      expect(info.seatCount, 10);
      expect(info.youSeat, 9);
      await a.send(const Leave());
      await createPoker(a, seats: PokerConfig.minSeats);
      expect(lastOf<RoomMsg>(a).info.seats, hasLength(2));
    });

    test('bad create / seat values are bad_request', () async {
      ClientMsg parse(Map<String, Object?> j) =>
          decodeClientFrame(jsonEncode(j), maxSeat: maxSeatIndex);
      void bad(Map<String, Object?> j) => expect(
          () => parse(j),
          throwsA(isA<ProtocolException>()
              .having((e) => e.code, 'code', ErrorCode.badRequest)));
      const c = {'t': 'createRoom', 'botDifficulty': 'easy'};
      bad({...c, 'game': 'chess'});
      bad({...c, 'game': 'poker', 'seats': 11});
      bad({...c, 'game': 'poker', 'seats': 1});
      bad({...c, 'game': '29', 'seats': 6});
      bad({...c, 'game': 'poker', 'seats': 4, 'seat': 4});
      bad({...c, 'seat': 4}); // 29 keeps seats 0..3
      bad({'t': 'setSeats', 'seats': 11});
      bad({'t': 'sit', 'seat': 10});
      bad({
        't': 'pokerAction',
        'actionId': 'abcdefgh',
        'expectedVersion': 0,
        'move': {'type': 'raise'}
      });
      bad({
        't': 'pokerAction',
        'actionId': 'abcdefgh',
        'expectedVersion': 0,
        'move': {'type': 'bid', 'value': 16}
      });
      expect(parse({...c, 'game': 'poker', 'seats': 10, 'seat': 9}),
          isA<CreateRoom>());
      expect(parse({'t': 'sit', 'seat': 9}), isA<Sit>());
      // The default parser (protocol v1 as published) still says 0..3.
      expect(
          () => decodeClientFrame(jsonEncode({'t': 'sit', 'seat': 4})),
          throwsA(isA<ProtocolException>()));
      for (final m in <ClientMsg>[
        const CreateRoom(
            botDifficulty: BotDifficulty.hard,
            game: GameKind.poker,
            seats: 10,
            seat: 7),
        const SetSeats(seats: 3),
        const PokerActionMsg(
            actionId: 'abcdefgh', expectedVersion: 3, move: RaiseMove(120)),
        const PokerActionMsg(
            actionId: 'abcdefgh', expectedVersion: 0, move: FoldMove()),
        const Hello(
            protocol: 1,
            token: 't',
            appVersion: '1',
            name: 'Ann',
            games: ['29', 'poker']),
      ]) {
        final back = parse(m.toJson());
        expect(back.toJson(), m.toJson());
      }
    });

    test('a client without "poker" in hello.games cannot join a poker room',
        () async {
      final h = Harness();
      final a = await h.client('alice');
      final code = await createPoker(a);
      final old = SimClient(
          uid: 'old',
          name: 'Old app',
          registry: h.registry,
          clock: h.clock,
          rng: Random(3));
      h.attachAuditor(old.outbox, 'old');
      await old.hello(games: null);
      await old.send(JoinRoom(rid: 'j', code: code));
      expect(lastError(old).code, ErrorCode.upgradeRequired);
      expect(lastError(old).re, 'j');
      // A 29 room is fine for it.
      final b = await h.client('bob');
      final code29 = await createRoom(b);
      await old.send(JoinRoom(rid: 'j2', code: code29));
      expect(lastOf<RoomMsg>(old).info.game, '29');
      h.expectNoLeaks();
    });

    test('game-specific messages are refused in the other game', () async {
      final h = Harness();
      final a = await h.client('alice');
      await createRoom(a);
      await a.send(const SetSeats(rid: 's', seats: 3));
      expect(lastError(a).code, ErrorCode.badRequest);
      await a.send(const PokerActionMsg(
          rid: 'p', actionId: 'abcdefgh', expectedVersion: 0,
          move: FoldMove()));
      expect(lastError(a).code, ErrorCode.badRequest);
      await a.send(const Sit(rid: 'x', seat: 5));
      expect(lastError(a).code, ErrorCode.badRequest);

      final b = await h.client('bob');
      await createPoker(b, seats: 2);
      await b.send(const Start());
      await b.send(ActionMsg(
          rid: 'a',
          actionId: 'abcdefgh',
          expectedVersion: 0,
          move: Move.fromJson(const {'type': 'pass'})));
      expect(lastError(b).code, ErrorCode.badRequest);
      await b.send(const SkipVote(rid: 'sk', accept: true));
      expect(lastError(b).code, ErrorCode.badRequest);
    });
  });

  group('lobby', () {
    test('join fills the first free seat; sit / swap up to seat 9', () async {
      final h = Harness();
      final a = await h.client('alice');
      final code = await createPoker(a, seats: 10);
      final b = await h.client('bob');
      await b.send(JoinRoom(code: code));
      expect(lastOf<RoomMsg>(b).info.youSeat, 1);
      await b.send(const Sit(rid: 's', seat: 9));
      expect(lastOf<RoomMsg>(b).info.youSeat, 9);
      await a.send(const Swap(rid: 'w', a: 0, b: 7));
      expect(lastOf<RoomMsg>(a).info.youSeat, 7);
      final c = await h.client('carol');
      await c.send(JoinRoom(code: code, seat: 8));
      expect(lastOf<RoomMsg>(c).info.youSeat, 8);
      await c.send(const Sit(rid: 'bad', seat: 9));
      expect(lastError(c).code, ErrorCode.seatTaken);
      h.expectNoLeaks();
    });

    test('setSeats: grow, shrink moving players down, refuse when full',
        () async {
      final h = Harness();
      final a = await h.client('alice');
      final code = await createPoker(a, seats: 6);
      final b = await h.client('bob');
      await b.send(JoinRoom(code: code, seat: 5));
      final c = await h.client('carol');
      await c.send(JoinRoom(code: code, seat: 4));

      await b.send(const SetSeats(rid: 'nb', seats: 3));
      expect(lastError(b).code, ErrorCode.notHost);

      await a.send(const SetSeats(rid: 'g', seats: 10));
      var info = lastOf<RoomMsg>(a).info;
      expect(info.seatCount, 10);
      expect(info.seats, hasLength(10));
      expect(info.seats[5].name, 'Name bob');

      await a.send(const SetSeats(rid: 's', seats: 3));
      info = lastOf<RoomMsg>(a).info;
      expect(info.seatCount, 3);
      expect(info.seats.map((s) => s.kind), ['human', 'human', 'human']);
      // Movers keep their order: carol (seat 4) → 1, bob (seat 5) → 2.
      expect(lastOf<RoomMsg>(c).info.youSeat, 1, reason: 'moved down');
      expect(lastOf<RoomMsg>(b).info.youSeat, 2);
      expect(pokerActor(h).room.seats, hasLength(3));

      await a.send(const SetSeats(rid: 'f', seats: 2));
      expect(lastError(a).code, ErrorCode.roomFull);
      expect(pokerActor(h).room.seatCount, 3);

      await b.send(const Ready(ready: true));
      await c.send(const Ready(ready: true));
      await a.send(const Start());
      await a.send(const SetSeats(rid: 'p', seats: 4));
      expect(lastError(a).code, ErrorCode.roomInProgress);
      expect(pstate(h).config.seats, 3);
      h.expectNoLeaks();
    });

    test('start fills empty seats with bots of the chosen difficulty',
        () async {
      final h = Harness();
      final a = await h.client('alice');
      await createPoker(a, seats: 5);
      await a.send(const SetBots(botDifficulty: BotDifficulty.hard));
      await a.send(const Start());
      final info = lastOf<RoomMsg>(a).info;
      expect(info.botDifficulty, 'hard');
      expect(info.seats.where((s) => s.kind == 'bot'), hasLength(4));
      expect(pstate(h).config.seats, 5);
      final st = lastOf<PokerStateMsg>(a);
      expect(st.view.seat, 0);
      expect(st.view.myHoleCards, hasLength(2));
      expect(st.view.seats, 5);
      h.expectNoLeaks();
    });
  });

  group('matches', () {
    test('10 seats: 3 humans + 7 bots play to the end; rematch', () async {
      final (h, cs) = await pokerRoom(humans: 3, seats: 10, seed: 3);
      await h.run(() => matchFinished(h));
      final a = pokerActor(h);
      final s = pstate(h);
      expect(s.config.seats, 10);
      expect(s.winner, isNotNull);
      expect(s.stacks.reduce((x, y) => x + y), 10 * 1000);
      expect(a.room.seats.where((x) => x.isBot), hasLength(7));
      expect(a.room.seats.fold(0, (n, x) => n + x.wins), 1);
      expect(a.room.seats[s.winner!].wins, 1);
      final info = lastOf<RoomMsg>(cs[0]).info;
      expect(info.status, 'lobby');
      expect(info.seats[s.winner!].wins, 1);
      for (final x in a.room.seats.where((x) => x.isHuman)) {
        expect(x.ready, isFalse, reason: 'rematch vote reset');
      }
      // Busted humans stayed in the room (members) to the end.
      expect(a.room.memberUids, {'u0', 'u1', 'u2'});
      // Every human saw the final state (match end) with the result.
      for (final c in cs) {
        final st = lastOf<PokerStateMsg>(c);
        expect(st.view.phase, PokerPhase.matchEnd);
        expect(st.view.winner, s.winner);
        expect(st.legal.isEmpty, isTrue);
      }
      h.expectNoLeaks();
      expect(h.auditor.pokerStatesChecked, greaterThan(100));
      expect(h.auditor.hiddenHoleCardChecks, greaterThan(100));

      // Rematch: votes, then a fresh match (versions restart).
      await cs[1].send(const Ready(ready: true));
      await cs[2].send(const Ready(ready: true));
      await cs[0].send(const Start(rid: 'again'));
      expect(pokerActor(h).room.matchNo, 2);
      expect(pstate(h).stateVersion, 0);
      await h.run(() => matchFinished(h, matchNo: 2));
      expect(pokerActor(h).room.seats.fold(0, (n, x) => n + x.wins), 2);
      h.expectNoLeaks();
    });

    test('heads-up humans with resends: each action applied once', () async {
      final (h, cs) =
          await pokerRoom(humans: 2, seats: 2, seed: 7, resend: 0.3);
      await h.run(() => matchFinished(h));
      final log = await h.store.loadActions(pokerActor(h).roomId);
      final ids = [
        for (final x in log)
          if (x.source == 'human') x.actionId
      ];
      expect(ids.toSet().length, ids.length);
      expect([for (final x in log) x.stateVersion],
          [for (var v = 1; v <= pstate(h).stateVersion; v++) v]);
      expect(cs.fold(0, (n, c) => n + c.duplicates), greaterThan(0));
      h.expectNoLeaks();
    });

    test('several seat counts (2..10) with Hard bots finish', () async {
      for (final n in [2, 3, 6, 9]) {
        final (h, _) = await pokerRoom(
            humans: 1, seats: n, seed: 10 + n, d: BotDifficulty.hard);
        await h.run(() => matchFinished(h));
        expect(pstate(h).config.seats, n);
        h.expectNoLeaks();
      }
    });

    test('idempotent retry, stale version, illegal move', () async {
      final (h, cs) =
          await pokerRoom(humans: 2, seats: 2, playMoves: false, seed: 5);
      final s0 = pstate(h);
      final t = s0.turn!;
      final me = cs[t];
      final other = cs[1 - t];
      final legal = lastOf<PokerStateMsg>(me).legal;
      expect(legal.isEmpty, isFalse);
      expect(lastOf<PokerStateMsg>(other).legal.isEmpty, isTrue);
      final act = PokerActionMsg(
          rid: 'r1',
          actionId: 'retry-0001',
          expectedVersion: s0.stateVersion,
          move: const CallMove());
      await me.send(act);
      final first = lastOf<ActionResult>(me);
      expect(first.accepted, isTrue);
      expect(first.duplicate, isFalse);
      final v1 = pstate(h).stateVersion;
      expect(v1, s0.stateVersion + 1);
      final commits = h.store.commitCount;
      await me.send(act);
      final dup = lastOf<ActionResult>(me);
      expect(dup.accepted, isTrue);
      expect(dup.duplicate, isTrue);
      expect(dup.stateVersion, v1);
      expect(h.store.commitCount, commits, reason: 'not re-applied');
      expect(lastOf<PokerStateMsg>(me).stateVersion, v1, reason: 'resync');

      // A move against the old version: stale_version, nothing applied.
      final t2 = pstate(h).turn!;
      await cs[t2].send(PokerActionMsg(
          rid: 'r2',
          actionId: 'stale-0001',
          expectedVersion: s0.stateVersion,
          move: const CheckMove()));
      expect(lastOf<ActionResult>(cs[t2]).code, ErrorCode.staleVersion);
      expect(pstate(h).stateVersion, v1);

      // An illegal amount: illegal_move, and a retry answers the same.
      final ill = PokerActionMsg(
          rid: 'r3',
          actionId: 'illegal-001',
          expectedVersion: v1,
          move: const RaiseMove(1));
      await cs[t2].send(ill);
      expect(lastOf<ActionResult>(cs[t2]).code, ErrorCode.illegalMove);
      await cs[t2].send(ill);
      final again = lastOf<ActionResult>(cs[t2]);
      expect(again.code, ErrorCode.illegalMove);
      expect(again.duplicate, isTrue);

      // Not your turn.
      await cs[1 - t2].send(PokerActionMsg(
          rid: 'r4',
          actionId: 'noturn-001',
          expectedVersion: v1,
          move: const FoldMove()));
      expect(lastOf<ActionResult>(cs[1 - t2]).code, ErrorCode.notYourTurn);
      h.expectNoLeaks();
    });

    test('hand pause: bots wait until every human acks (or the timer)',
        () async {
      final (h, cs) = await pokerRoom(humans: 2, seats: 4, seed: 9);
      for (final c in cs) {
        c.autoAck = false;
      }
      await h.run(() => pokerActor(h).handPauseActive);
      final paused = lastOf<PokerStateMsg>(cs[0]);
      expect(paused.pauseUntil, isNotNull);
      final hand = paused.view.recentHandResults.last.handNumber;
      expect(paused.handAck!.hand, hand);
      expect(paused.handAck!.needed, [0, 1]);
      expect(paused.handAck!.acked, isEmpty);
      expect(paused.turnDeadline, isNull);
      final v = pstate(h).stateVersion;
      // Bots are held while the pause runs.
      h.clock.advance(const Duration(milliseconds: 50));
      await h.idle();
      expect(pstate(h).stateVersion, v);
      await cs[0].send(HandAck(handNumber: hand));
      expect(lastOf<PokerStateMsg>(cs[1]).handAck!.acked, [0]);
      expect(pokerActor(h).handPauseActive, isTrue);
      await cs[1].send(HandAck(handNumber: hand));
      expect(pokerActor(h).handPauseActive, isFalse, reason: 'all acked');
      expect(lastOf<PokerStateMsg>(cs[0]).pauseUntil, isNull);

      // The next pause ends on its own after pokerHandPause.
      await h.run(() => pokerActor(h).handPauseActive);
      h.clock.advance(ServerConfig.test.pokerHandPause);
      await h.idle();
      expect(pokerActor(h).handPauseActive, isFalse, reason: 'timer');
      h.expectNoLeaks();
    });

    test('busted players stay seated and watch the rest', () async {
      final (h, cs) = await pokerRoom(humans: 2, seats: 5, seed: 21);
      // u0 goes all-in whenever it may; u1 and the bots play normally.
      cs[0].playMoves = false;
      bool u0OnTurn() => !lastOf<PokerStateMsg>(cs[0]).legal.isEmpty;
      var n = 0;
      while (!pstate(h).busted[0] && !matchFinished(h)) {
        await h.run(
            () => u0OnTurn() || pstate(h).busted[0] || matchFinished(h),
            only: [cs[1]]);
        if (u0OnTurn()) {
          final st = lastOf<PokerStateMsg>(cs[0]);
          await cs[0].send(PokerActionMsg(
              actionId: 'allin-${n++}-x',
              expectedVersion: st.stateVersion,
              move: st.legal.canAllIn ? const AllInMove() : const CallMove()));
        }
      }
      expect(pstate(h).busted[0], isTrue,
          reason: 'u0 shoves every hand and must bust before the end');
      final a = pokerActor(h);
      final bustedAt = pstate(h).stateVersion;
      await h.run(() => pstate(h).stateVersion > bustedAt + 3 || matchFinished(h),
          only: [cs[1]]);
      expect(a.room.seatOf('u0'), 0, reason: 'still seated');
      final st = lastOf<PokerStateMsg>(cs[0]);
      expect(st.view.busted[0], isTrue);
      expect(st.view.myHoleCards, isEmpty);
      expect(st.legal.isEmpty, isTrue);
      expect(st.stateVersion, pstate(h).stateVersion,
          reason: 'still receives the table');
      await h.run(() => matchFinished(h), only: [cs[1]]);
      expect(a.room.memberUids, contains('u0'));
      h.expectNoLeaks();
    });
  });

  group('timers', () {
    test('a timed-out human checks or folds (to-<v>); two in a row: away',
        () async {
      final (h, cs) = await pokerRoom(
          humans: 2, seats: 2, playMoves: false, timers: true, seed: 2);
      final a = pokerActor(h);
      final s0 = pstate(h);
      final t = s0.turn!;
      final st = lastOf<PokerStateMsg>(cs[t]);
      expect(st.turnDeadline, h.clock.nowMs() + 30000);
      expect(st.turnLimitMs, 30000);
      h.clock.advance(const Duration(seconds: 30));
      await h.idle();
      final log = await h.store.loadActions(a.roomId);
      final x = log.last;
      expect(x.source, 'timeout');
      expect(x.actionId, 'to-${s0.stateVersion}');
      final expected = PokerEngine.legalActions(s0, t).canCheck
          ? const CheckMove()
          : const FoldMove();
      expect(PokerMove.fromJson(x.move), expected);
      expect(a.room.seats[t].timeouts, 1);

      // Keep timing out until some seat reaches 2 and goes away.
      await advanceUntil(h, () => a.room.seats.any((s) => s.away));
      final awaySeat = a.room.seats.indexWhere((s) => s.away);
      expect(awaySeat, isNot(-1));
      expect(a.room.seats[awaySeat].control, SeatControl.bot);
      expect(lastOf<RoomMsg>(cs[0]).info.seats[awaySeat].away, isTrue);

      // reclaimSeat hands it back at the next hand boundary.
      await cs[awaySeat].send(const ReclaimSeat(rid: 'back'));
      await advanceUntil(
          h, () => a.room.seats[awaySeat].control == SeatControl.human);
      expect(a.room.seats[awaySeat].control, SeatControl.human);
      expect(a.room.seats[awaySeat].away, isFalse);
      h.expectNoLeaks();
    });

    test('a move racing its timeout: exactly one commit', () async {
      for (final humanFirst in [false, true]) {
        final (h, cs) = await pokerRoom(
            humans: 2, seats: 2, playMoves: false, timers: true, seed: 4);
        final a = pokerActor(h);
        final s0 = pstate(h);
        final t = s0.turn!;
        final deadline = lastOf<PokerStateMsg>(cs[t]).turnDeadline!;
        h.clock.advance(Duration(milliseconds: deadline - h.clock.nowMs() - 1));
        await h.idle();
        final move = PokerActionMsg(
            rid: 'race',
            actionId: 'race-00001',
            expectedVersion: s0.stateVersion,
            move: const CallMove());
        if (humanFirst) {
          final f = cs[t].send(move);
          h.clock.advance(const Duration(milliseconds: 1));
          await f;
        } else {
          h.clock.advance(const Duration(milliseconds: 1));
          await cs[t].send(move);
        }
        await h.idle();
        final log = await h.store.loadActions(a.roomId);
        final atV = log.where((x) => x.stateVersion == s0.stateVersion + 1);
        expect(atV, hasLength(1), reason: 'humanFirst=$humanFirst');
        final r = lastOf<ActionResult>(cs[t]);
        if (atV.single.source == 'human') {
          expect(r.accepted, isTrue);
        } else {
          expect(atV.single.source, 'timeout');
          expect(r.code, ErrorCode.staleVersion);
        }
        h.expectNoLeaks();
      }
    });

    test('disconnect: 60 s grace, then a bot; reclaim at the next hand',
        () async {
      final (h, cs) =
          await pokerRoom(humans: 2, seats: 4, timers: true, seed: 6);
      final a = pokerActor(h);
      final roomId = a.roomId;
      // u1 drops (connection closed).
      await cs[1].session.connectionClosed();
      h.clients.remove(cs[1]);
      expect(a.isConnected(1), isFalse);
      // Within the grace the seat stays human-controlled.
      h.clock.advance(const Duration(seconds: 30));
      await h.idle();
      if (pstate(h).phase != PokerPhase.matchEnd) {
        expect(a.room.seats[1].control, SeatControl.human);
      }
      // Play on (u0 plays; u1's turns time out) past the grace.
      await h.run(() =>
          a.room.seats[1].control == SeatControl.bot || matchFinished(h));
      if (matchFinished(h)) {
        markTestSkipped('match ended before the grace ran out');
        return;
      }
      expect(a.room.seats[1].away, isFalse, reason: 'disconnect, not away');
      // Bot plays u1's seat now.
      final vBot = pstate(h).stateVersion;
      await h.run(() => pstate(h).stateVersion > vBot + 5 || matchFinished(h));
      // u1 comes back mid-hand: the seat returns at the next hand boundary.
      final hand = pstate(h).handNumber;
      final back = await reconnect(h, 'u1', roomId);
      expect(lastOf<PokerStateMsg>(back).view.seat, 1);
      await h.run(() =>
          a.room.seats[1].control == SeatControl.human || matchFinished(h));
      if (!matchFinished(h)) {
        expect(pstate(h).handNumber, greaterThan(hand),
            reason: 'handed back only at a hand boundary');
        final log = await h.store.loadActions(roomId);
        final botMovesThisHand = log.where((x) =>
            x.seat == 1 &&
            x.source == 'bot' &&
            x.stateVersion > pstate(h).stateVersion);
        expect(botMovesThisHand, isEmpty);
      }
      await h.run(() => matchFinished(h));
      h.expectNoLeaks();
    });

    test('host migration in the lobby; host leaving sends hostChanged',
        () async {
      final h = Harness(policyFactory: TimerPolicy.new);
      final a = await h.client('alice');
      final code = await createPoker(a, seats: 6);
      final b = await h.client('bob');
      h.clock.advance(const Duration(milliseconds: 5));
      await b.send(JoinRoom(code: code));
      final c = await h.client('carol');
      h.clock.advance(const Duration(milliseconds: 5));
      await c.send(JoinRoom(code: code));
      await a.session.connectionClosed();
      h.clock.advance(const Duration(seconds: 59));
      await h.idle();
      expect(pokerActor(h).room.hostUid, 'alice');
      h.clock.advance(const Duration(seconds: 2));
      await h.idle();
      expect(pokerActor(h).room.hostUid, 'bob');
      final hc = lastOf<HostChanged>(c);
      expect(hc.reason, 'disconnected');
      expect(hc.name, 'Name bob');
      // The new host can change the seat count; then leaves.
      await b.send(const SetSeats(rid: 's', seats: 3));
      expect(lastOf<RoomMsg>(c).info.seatCount, 3);
      await b.send(const Leave(rid: 'l'));
      expect(lastOf<HostChanged>(c).reason, 'left');
      expect(pokerActor(h).room.hostUid, 'carol');
      expect(lastOf<RoomMsg>(c).info.hostPlayerId,
          lastOf<RoomMsg>(c).info.youPlayerId);
      h.expectNoLeaks();
    });
  });

  group('persistence', () {
    test('restart mid-hand on SQLite resumes the match', () async {
      final dir = await Directory.systemTemp.createTemp('poker_restart');
      final path = '${dir.path}/rooms.db';
      var clock = FakeClock();
      var store = SqliteRoomStore.open(path);
      RoomRegistry newRegistry(int seed) => RoomRegistry(
            store: store,
            bots: InlineBotRunner(
                botFor: fastTestBot, pokerBotFor: fastTestPokerBot),
            clock: clock,
            config: ServerConfig.test,
            ids: IdGenerator(Random(seed)),
          );
      final auditor = PrivacyAuditor();
      var registry = newRegistry(11);
      SimClient newClient(String uid, int tag) {
        final c = SimClient(
            uid: uid,
            name: 'P$uid',
            registry: registry,
            clock: clock,
            rng: Random(tag));
        final reg = registry;
        c.outbox.onSend = (msg, wire) {
          RoomActor? actor;
          for (final a in reg.actors) {
            if (a.room.seatOf(uid) != null) actor = a;
          }
          actor == null
              ? auditor.checkDetached(uid, msg, wire)
              : auditor.check(actor, uid, msg, wire);
        };
        return c;
      }

      var cs = [newClient('u0', 1), newClient('u1', 2)];
      for (final c in cs) {
        await c.hello();
      }
      final code = await createPoker(cs[0], seats: 6);
      await cs[1].send(JoinRoom(code: code));
      await cs[1].send(const Ready(ready: true));
      await cs[0].send(const Start());
      final roomId = registry.actors.single.roomId;
      PokerState st() =>
          (registry.actors.single as PokerRoomActor).room.poker!.state;
      Future<void> runUntil(bool Function() done) => drive(
          clock: clock,
          actors: () => registry.actors,
          clients: cs,
          done: done);

      // Mid-hand: some actions into a hand (board dealt, hand not over).
      await runUntil(() =>
          st().stateVersion >= 25 &&
          st().board.isNotEmpty &&
          st().phase != PokerPhase.matchEnd);
      final v = st().stateVersion;
      final before = st().toJson();
      final lastHuman = (await store.loadActions(roomId))
          .lastWhere((a) => a.source == 'human');

      // Crash: everything in memory is gone; reopen the file.
      await store.close();
      clock = FakeClock(startMs: clock.nowMs() + 5000);
      store = SqliteRoomStore.open(path);
      registry = newRegistry(99);
      expect(await registry.loadActiveRooms(), 1);
      expect(registry.actors.single, isA<PokerRoomActor>());
      expect(st().stateVersion, v);
      expect(st().toJson(), before, reason: 'exact state restored');

      cs = [newClient('u0', 3), newClient('u1', 4)];
      for (final c in cs) {
        await c.hello(roomId: roomId);
        expect(c.outbox.last<PokerStateMsg>()!.stateVersion, v);
        expect(c.outbox.last<RoomMsg>()!.info.game, 'poker');
      }
      // A re-sent action from before the crash is a duplicate.
      final who = lastHuman.seat == 0 ? cs[0] : cs[1];
      await who.send(PokerActionMsg(
          rid: 'resend',
          actionId: lastHuman.actionId,
          expectedVersion: lastHuman.stateVersion - 1,
          move: PokerMove.fromJson(lastHuman.move)));
      final dup = who.outbox.last<ActionResult>()!;
      expect(dup.accepted, isTrue);
      expect(dup.duplicate, isTrue);
      expect(store.commitCount, 0);

      await runUntil(() =>
          (registry.actors.single as PokerRoomActor).room.status ==
          RoomStatus.lobby);
      final log = await store.loadActions(roomId);
      expect([for (final a in log) a.stateVersion],
          [for (var k = 1; k <= st().stateVersion; k++) k]);
      expect(auditor.violations, isEmpty);
      await store.close();
      await dir.delete(recursive: true);
    });
  });

  group('privacy', () {
    test('negative controls: the auditor catches leaked hole cards',
        () async {
      final (h, cs) =
          await pokerRoom(humans: 2, seats: 3, playMoves: false, seed: 8);
      final a = pokerActor(h);
      final s = pstate(h);
      // Seat 1's view sent to seat 0's player.
      final leak = PokerStateMsg(
        roomId: a.roomId,
        stateVersion: s.stateVersion,
        view: PokerEngine.viewFor(s, 1),
        legal: PokerLegalActions.none,
        serverNow: 0,
        seats: const [],
      );
      final auditor = PrivacyAuditor();
      auditor.check(a, 'u0', leak,
          (jsonDecode(jsonEncode(leak.toJson())) as Map)
              .cast<String, Object?>());
      expect(auditor.violations, isNotEmpty);
      // A room message carrying a card.
      final auditor2 = PrivacyAuditor();
      final room = lastOf<RoomMsg>(cs[0]);
      final wire = (jsonDecode(jsonEncode(room.toJson())) as Map)
          .cast<String, Object?>()
        ..['x'] = s.holeCards[1].first.code;
      auditor2.check(a, 'u0', room, wire);
      expect(auditor2.violations, isNotEmpty);
      // Legal actions to a seat that is not on turn.
      final off = (s.turn! + 1) % 3;
      final offUid = a.room.seats[off].uid;
      if (offUid != null) {
        final auditor3 = PrivacyAuditor();
        final bad = PokerStateMsg(
          roomId: a.roomId,
          stateVersion: s.stateVersion,
          view: PokerEngine.viewFor(s, off),
          legal: PokerEngine.legalActions(s, s.turn!),
          serverNow: 0,
          seats: const [],
        );
        auditor3.check(a, offUid, bad,
            (jsonDecode(jsonEncode(bad.toJson())) as Map)
                .cast<String, Object?>());
        expect(auditor3.violations, isNotEmpty);
      }
    });
  });
}
