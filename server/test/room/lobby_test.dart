import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/testing.dart';
import 'package:test/test.dart';

import '../support/harness.dart';

void main() {
  group('hello', () {
    test('welcome, then commands work; ping', () async {
      final h = Harness();
      final a = await h.client('alice', name: '  Alice  ');
      final w = lastOf<Welcome>(a);
      expect(w.uid, 'alice');
      expect(w.name, 'Alice');
      expect(w.re, 'h');
      expect(w.roomId, isNull);
      await a.send(const Ping(rid: 'p', ts: 42));
      expect(lastOf<Pong>(a).ts, 42);
      h.expectNoLeaks();
    });

    test('anything before hello is refused and closes 4000', () async {
      final h = Harness();
      final out = RecordingOutbox();
      final s = ClientSession(
          outbox: out,
          auth: DevAuthenticator(),
          registry: h.registry,
          config: h.config,
          clock: h.clock);
      await s.handle(const Ping(ts: 1));
      expect(out.last<ErrorMsg>()!.code, ErrorCode.unauthenticated);
      expect(out.closeCode, CloseCodes.helloRequired);
    });

    test('bad token, wrong protocol, old app, second hello', () async {
      final h = Harness(config: const ServerConfig(minAppVersion: '1.2.0'));
      final out = RecordingOutbox();
      final s = ClientSession(
          outbox: out,
          auth: DevAuthenticator(),
          registry: h.registry,
          config: h.config,
          clock: h.clock);
      Hello hello(
              {String token = 'dev:bob',
              int protocol = 1,
              String v = '1.2.0'}) =>
          Hello(protocol: protocol, token: token, appVersion: v, name: 'Bob');
      await s.handle(hello(token: 'firebase-xyz'));
      expect(out.last<ErrorMsg>()!.code, ErrorCode.unauthenticated);
      await s.handle(hello(protocol: 2));
      expect(out.last<ErrorMsg>()!.code, ErrorCode.upgradeRequired);
      await s.handle(hello(v: '1.1.9+40'));
      final up = out.last<ErrorMsg>()!;
      expect(up.code, ErrorCode.upgradeRequired);
      expect(up.minAppVersion, '1.2.0');
      expect(s.user, isNull);
      await s.handle(hello());
      expect(out.last<Welcome>()!.uid, 'bob');
      await s.handle(hello());
      expect(out.closeCode, CloseCodes.policy);
    });

    test('dev auth refuses production environments', () {
      expect(() => DevAuthenticator(env: {'K_SERVICE': 'x'}), throwsStateError);
      expect(
          () => DevAuthenticator(env: {'PRODUCTION': '1'}), throwsStateError);
    });

    test('a bad frame gets bad_request with the rid echoed', () async {
      final h = Harness();
      final a = await h.client('alice');
      await a.session.handleFrame('{"t":"sit","seat":7,"rid":"q1"}');
      final e = lastError(a);
      expect(e.code, ErrorCode.badRequest);
      expect(e.re, 'q1');
    });
  });

  group('create and join', () {
    test('create: 6-digit code, host seated at the chosen seat', () async {
      final h = Harness();
      final a = await h.client('alice');
      final code = await createRoom(a, seat: 1);
      expect(code, matches(RegExp(r'^\d{6}$')));
      final r = lastOf<RoomMsg>(a).info;
      expect(lastOf<RoomMsg>(a).re, 'c');
      expect(r.status, 'lobby');
      expect(r.youSeat, 1);
      expect(r.youPlayerId, 'p1');
      expect(r.hostPlayerId, 'p1');
      expect(r.seats[1].kind, 'human');
      expect(r.seats[1].name, 'Name alice');
      expect([r.seats[0].kind, r.seats[2].kind, r.seats[3].kind],
          ['empty', 'empty', 'empty']);
      expect(h.store.insertCount, 1);
      h.expectNoLeaks();
    });

    test('auto-seat order: host partner first, then the others', () async {
      final h = Harness();
      final a = await h.client('alice');
      final code = await createRoom(a);
      final seats = <int>[];
      for (final uid in ['bob', 'cara', 'dev']) {
        final c = await h.client(uid);
        await c.send(JoinRoom(rid: 'j', code: code));
        seats.add(lastOf<RoomMsg>(c).info.youSeat!);
      }
      expect(seats, [2, 1, 3]);
      final e = await h.client('eve');
      await e.send(JoinRoom(code: code));
      expect(lastError(e).code, ErrorCode.roomFull);
      h.expectNoLeaks();
    });

    test('join a requested seat; seat_taken; unknown code', () async {
      final h = Harness();
      final a = await h.client('alice');
      final code = await createRoom(a);
      final b = await h.client('bob');
      await b.send(JoinRoom(code: code, seat: 3));
      expect(lastOf<RoomMsg>(b).info.youSeat, 3);
      final c = await h.client('cara');
      await c.send(JoinRoom(code: code, seat: 3));
      expect(lastError(c).code, ErrorCode.seatTaken);
      final wrong = code == '000000' ? '000001' : '000000';
      await c.send(JoinRoom(code: wrong));
      expect(lastError(c).code, ErrorCode.roomNotFound);
    });

    test('everyone sees joins; names are made unique; no uids leak', () async {
      final h = Harness();
      final a = await h.client('alice', name: 'Sam');
      final code = await createRoom(a);
      final b = await h.client('bob', name: 'Sam');
      await b.send(JoinRoom(code: code));
      final seen = lastOf<RoomMsg>(a).info;
      expect(seen.seats[2].name, 'Sam (2)');
      expect(seen.seats[2].playerId, 'p2');
      expect(seen.seats[2].connected, isTrue);
      h.expectNoLeaks();
    });

    test('one open room per uid: already_in_room carries the roomId', () async {
      final h = Harness();
      final a = await h.client('alice');
      final code = await createRoom(a);
      final roomId = lastOf<RoomMsg>(a).info.roomId;
      await a.send(const CreateRoom(botDifficulty: BotDifficulty.easy));
      final e = lastError(a);
      expect(e.code, ErrorCode.alreadyInRoom);
      expect(e.roomId, roomId);
      final b = await h.client('bob');
      final code2 = await createRoom(b);
      await a.send(JoinRoom(code: code2));
      expect(lastError(a).code, ErrorCode.alreadyInRoom);
      // Re-joining your own room is a resume, not an error.
      await a.send(JoinRoom(rid: 'again', code: code));
      expect(lastOf<RoomMsg>(a).re, 'again');
    });

    test('server_full beyond maxOpenRooms', () async {
      final h = Harness(config: const ServerConfig(maxOpenRooms: 2));
      for (final uid in ['a1', 'a2']) {
        await createRoom(await h.client(uid));
      }
      final c = await h.client('a3');
      await c.send(const CreateRoom(botDifficulty: BotDifficulty.easy));
      expect(lastError(c).code, ErrorCode.serverFull);
    });
  });

  group('room codes', () {
    test('6 digits, zero padded, deterministic for a seed', () {
      final a = IdGenerator(Random(5)), b = IdGenerator(Random(5));
      final codes = [for (var i = 0; i < 200; i++) a.roomCode()];
      expect(codes, [for (var i = 0; i < 200; i++) b.roomCode()]);
      for (final c in codes) {
        expect(c, matches(RegExp(r'^\d{6}$')));
      }
      expect(a.roomId(), matches(RegExp(r'^r_[a-z2-7]{20}$')));
    });

    test('a colliding code is retried', () async {
      final h = Harness();
      final ids = _ScriptedIds(['111111', '111111', '111111', '222222']);
      final reg = RoomRegistry(
          store: h.store,
          bots: h.bots,
          clock: h.clock,
          config: h.config,
          ids: ids);
      final o1 = RecordingOutbox(), o2 = RecordingOutbox();
      await reg.createRoom(
          'u1', 'One', const CreateRoom(botDifficulty: BotDifficulty.easy), o1);
      await reg.createRoom(
          'u2', 'Two', const CreateRoom(botDifficulty: BotDifficulty.easy), o2);
      expect(o1.last<RoomMsg>()!.info.code, '111111');
      expect(o2.last<RoomMsg>()!.info.code, '222222');
    });

    test('codes taken in the store (not in memory) are also skipped', () async {
      final store = InMemoryRoomStore();
      await store.insertRoom(const StoredRoom(
          roomId: 'r_other',
          code: '111111',
          status: 'lobby',
          revision: 1,
          memberUids: [],
          snapshot: {},
          updatedAtMs: 0,
          expireAtMs: 1 << 50));
      final h = Harness(store: store);
      final reg = RoomRegistry(
          store: store,
          bots: h.bots,
          clock: h.clock,
          config: h.config,
          ids: _ScriptedIds(['111111', '333333']));
      final o = RecordingOutbox();
      await reg.createRoom(
          'u1', 'One', const CreateRoom(botDifficulty: BotDifficulty.easy), o);
      expect(o.last<RoomMsg>()!.info.code, '333333');
    });

    test('pickFreeCode gives up after the attempt limit', () async {
      final code = await pickFreeCode(IdGenerator(Random(1)), (_) async => true,
          attempts: 5);
      expect(code, isNull);
    });
  });

  group('lobby commands', () {
    late Harness h;
    late SimClient a, b, c;
    late String code;
    setUp(() async {
      h = Harness();
      a = await h.client('alice');
      code = await createRoom(a);
      b = await h.client('bob');
      await b.send(JoinRoom(code: code)); // seat 2
      c = await h.client('cara');
      await c.send(JoinRoom(code: code)); // seat 1
    });
    tearDown(() => h.expectNoLeaks());

    test('sit moves yourself to an empty seat only', () async {
      await c.send(const Sit(rid: 's', seat: 3));
      expect(lastOf<RoomMsg>(c).info.youSeat, 3);
      expect(lastOf<RoomMsg>(a).info.seats[1].kind, 'empty');
      await c.send(const Sit(seat: 0));
      expect(lastError(c).code, ErrorCode.seatTaken);
    });

    test('swap is host-only; teams follow seats', () async {
      await b.send(const Swap(a: 0, b: 1));
      expect(lastError(b).code, ErrorCode.notHost);
      await a.send(const Swap(a: 1, b: 2)); // cara <-> bob
      expect(lastOf<RoomMsg>(b).info.youSeat, 1);
      expect(lastOf<RoomMsg>(c).info.youSeat, 2);
      await a.send(const Swap(a: 0, b: 3)); // host to an empty seat
      expect(lastOf<RoomMsg>(a).info.youSeat, 3);
      await a.send(const Swap(a: 2, b: 2));
      expect(lastError(a).code, ErrorCode.badRequest);
    });

    test('kick: host-only, not yourself, bans the uid', () async {
      final bobId = lastOf<RoomMsg>(b).info.youPlayerId!;
      await c.send(Kick(playerId: bobId));
      expect(lastError(c).code, ErrorCode.notHost);
      await a.send(const Kick(playerId: 'p1'));
      expect(lastError(a).code, ErrorCode.badRequest);
      await a.send(Kick(playerId: bobId));
      expect(b.outbox.last<Kicked>(), isNotNull);
      expect(lastOf<RoomMsg>(a).info.seats[2].kind, 'empty');
      await b.send(JoinRoom(code: code));
      expect(lastError(b).code, ErrorCode.roomNotFound);
      await b.send(const Ready(ready: true));
      expect(lastError(b).code, ErrorCode.notInRoom);
    });

    test('setBots and ready', () async {
      await b.send(const SetBots(botDifficulty: BotDifficulty.hard));
      expect(lastError(b).code, ErrorCode.notHost);
      await a.send(const SetBots(botDifficulty: BotDifficulty.hard));
      expect(lastOf<RoomMsg>(b).info.botDifficulty, 'hard');
      await b.send(const Ready(ready: true));
      expect(lastOf<RoomMsg>(a).info.seats[2].ready, isTrue);
      expect(lastOf<RoomMsg>(a).info.seats[0].ready, isTrue,
          reason: 'host is ready');
    });

    test('start: host only, everyone ready; bots fill empty seats', () async {
      await b.send(const Start());
      expect(lastError(b).code, ErrorCode.notHost);
      await a.send(const Start());
      expect(lastError(a).code, ErrorCode.notReady);
      await b.send(const Ready(ready: true));
      await c.send(const Ready(ready: true));
      await a.send(const SetBots(botDifficulty: BotDifficulty.hard));
      final commits = h.store.commitCount;
      await a.send(const Start(rid: 'go'));
      expect(h.store.commitCount, commits + 1);
      final r = lastOf<RoomMsg>(a);
      expect(r.re, 'go');
      expect(r.info.status, 'playing');
      expect(r.info.matchNo, 1);
      expect(r.info.seats[3].kind, 'bot');
      expect(r.info.seats[3].control, 'bot');
      for (final p in [a, b, c]) {
        final s = lastOf<StateMsg>(p);
        expect(s.stateVersion, 0);
        expect(s.view.seat, lastOf<RoomMsg>(p).info.youSeat);
        expect(s.view.myHand, hasLength(4));
      }
      final actor = h.actorOf(a);
      expect(actor.room.botDifficulty, BotDifficulty.hard);
      expect(actor.room.status, RoomStatus.playing);
      // Lobby commands are refused while playing.
      await a.send(const Swap(a: 0, b: 1));
      expect(lastError(a).code, ErrorCode.roomInProgress);
      // New players cannot join a running match.
      final d = await h.client('dev');
      await d.send(JoinRoom(code: code));
      expect(lastError(d).code, ErrorCode.roomInProgress);
    });

    test('a disconnected player blocks start', () async {
      await b.send(const Ready(ready: true));
      await c.send(const Ready(ready: true));
      await c.session.connectionClosed();
      expect(lastOf<RoomMsg>(a).info.seats[1].connected, isFalse);
      await a.send(const Start());
      expect(lastError(a).code, ErrorCode.notReady);
    });

    test('leave in the lobby; host migrates to the earliest joined', () async {
      await c.send(const Leave(rid: 'bye'));
      expect(lastOf<Left>(c).re, 'bye');
      expect(lastOf<RoomMsg>(a).info.seats[1].kind, 'empty');
      final aliceId = lastOf<RoomMsg>(a).info.youPlayerId;
      expect(b.outbox.all<HostChanged>(), isEmpty);
      await a.send(const Leave());
      final info = lastOf<RoomMsg>(b).info;
      expect(info.hostPlayerId, info.youPlayerId,
          reason: 'bob is the new host');
      final hc = lastOf<HostChanged>(b);
      expect(hc.reason, 'left');
      expect(hc.previousPlayerId, aliceId);
      expect(hc.playerId, info.youPlayerId);
      expect(hc.name, info.seats[info.youSeat!].name);
      expect(hc.previousName, isNotNull);
      expect(a.outbox.all<HostChanged>(), isEmpty, reason: 'alice left');
      expect(await h.registry.roomIdForUid('alice'), isNull);
      // The last human leaving closes the room and frees the code.
      await b.send(const Leave());
      expect(h.registry.openRoomCount, 0);
      final row = await h.store.findOpenRoomByCode(code);
      expect(row, isNull);
      await a.send(JoinRoom(code: code));
      expect(lastError(a).code, ErrorCode.roomNotFound);
    });
  });

  group('close and expiry', () {
    test('closeRoom: roomClosed to all, code freed, row purged later',
        () async {
      final h = Harness();
      final a = await h.client('alice');
      final code = await createRoom(a);
      final b = await h.client('bob');
      await b.send(JoinRoom(code: code));
      final actor = h.actorOf(a);
      await actor.closeRoom('hostClosed');
      for (final c in [a, b]) {
        expect(lastOf<RoomClosed>(c).reason, 'hostClosed');
      }
      expect(actor.isGone, isTrue);
      expect(h.registry.openRoomCount, 0);
      final row = (await h.store.loadRoom(actor.roomId))!;
      expect(row.status, 'closed');
      expect(row.memberUids, isEmpty);
      expect(await h.registry.roomIdForUid('alice'), isNull);
      await b.send(const Ready(ready: true));
      expect(lastError(b).code, ErrorCode.notInRoom);
      expect(await h.registry.purgeExpired(), 0);
      h.clock.advance(h.config.closedRetention);
      // Alice can create a room again (fresh expiry, not purged).
      await createRoom(a);
      expect(await h.registry.purgeExpired(), 1);
      expect(await h.store.loadRoom(actor.roomId), isNull);
      h.expectNoLeaks();
    });
  });

  group('connections', () {
    test('resume with hello{roomId}; newest connection wins', () async {
      final h = Harness();
      final a = await h.client('alice');
      await createRoom(a);
      final roomId = lastOf<RoomMsg>(a).info.roomId;
      final a2 = SimClient(
          uid: 'alice',
          name: 'Alice',
          registry: h.registry,
          clock: h.clock,
          rng: Random(1));
      h.attachAuditor(a2.outbox, 'alice');
      await a2.hello(roomId: roomId);
      expect(lastOf<Welcome>(a2).roomId, roomId);
      expect(lastOf<RoomMsg>(a2).info.youSeat, 0);
      expect(a.outbox.closeCode, CloseCodes.replaced);
      // The replaced connection can no longer act for the seat.
      await a.send(const Ready(ready: true));
      expect(h.actorOf(a2).room.seats[0].ready, isTrue, reason: 'host default');
      expect(a2.outbox.closeCode, isNull);
      // The old socket closing must not mark the seat disconnected.
      await a.session.connectionClosed();
      expect(h.actorOf(a2).isConnected(0), isTrue);
      // A wrong roomId is room_not_found (same answer as a closed room).
      final a3 = SimClient(
          uid: 'alice',
          name: 'A',
          registry: h.registry,
          clock: h.clock,
          rng: Random(2));
      await a3.hello(roomId: 'r_aaaaaaaaaaaaaaaaaaaa');
      expect(lastError(a3).code, ErrorCode.roomNotFound);
      h.expectNoLeaks();
    });
  });
}

class _ScriptedIds extends IdGenerator {
  _ScriptedIds(this.codes) : super(Random(3));
  final List<String> codes;
  int _i = 0;
  @override
  String roomCode() => codes[min(_i++, codes.length - 1)];
}
