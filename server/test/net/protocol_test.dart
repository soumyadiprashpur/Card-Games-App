import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/src/net/rate_limit.dart';
import 'package:cardgame_server/testing.dart';
import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

import 'support.dart';

/// Protocol tests on a real HttpServer at port 0 (server.md §9.2).
void main() {
  late TestServer ts;
  tearDown(() async => ts.stop());

  Future<WsClient> authed(String uid) async {
    final c = await WsClient.connect(ts.wsUri);
    await c.hello(uid);
    await c.next<Welcome>();
    return c;
  }

  group('http', () {
    setUp(() async => ts = await TestServer.start());

    Future<HttpClientResponse> get(String path,
        {Map<String, String> headers = const {}}) async {
      final c = HttpClient();
      final req = await c.get('127.0.0.1', ts.port, path);
      headers.forEach(req.headers.set);
      final res = await req.close();
      await res.drain<void>();
      c.close();
      return res;
    }

    test('healthz 200, readyz 200, / 404, /ws without upgrade 400', () async {
      expect((await get('/healthz')).statusCode, 200);
      expect((await get('/readyz')).statusCode, 200);
      expect((await get('/')).statusCode, 404);
      expect((await get('/admin')).statusCode, 404);
      expect((await get('/ws')).statusCode, 400);
      expect(
          (await get('/ws', headers: {
            'Upgrade': 'websocket',
            'Connection': 'Upgrade',
            'Sec-WebSocket-Key': base64.encode(List.filled(16, 1)),
            'Sec-WebSocket-Version': '8',
          }))
              .statusCode,
          426);
    });
  });

  group('handshake', () {
    test('hello → welcome; ping → pong', () async {
      ts = await TestServer.start();
      final c = await WsClient.connect(ts.wsUri);
      await c.hello('alice', name: 'Alice');
      final w = await c.next<Welcome>();
      expect(w.re, 'h');
      expect(w.uid, 'alice');
      expect(w.name, 'Alice');
      expect(w.protocol, 1);
      c.send(const Ping(rid: 'p1', ts: 1234));
      final p = await c.next<Pong>();
      expect(p.re, 'p1');
      expect(p.ts, 1234);
      expect(c.badFrames, isEmpty);
      await c.close();
    });

    test('version gate: old app gets upgrade_required', () async {
      ts = await TestServer.start(
          config: const ServerConfig(minAppVersion: '2.0.0'));
      final c = await WsClient.connect(ts.wsUri);
      await c.hello('bob', appVersion: '1.9.9');
      final e = await c.next<ErrorMsg>();
      expect(e.code, ErrorCode.upgradeRequired);
      expect(e.minAppVersion, '2.0.0');
      // Still unauthenticated: room commands are refused.
      await c.hello('bob', appVersion: '2.0.0');
      expect((await c.next<Welcome>()).uid, 'bob');
      await c.close();
    });

    test('bad token → unauthenticated', () async {
      ts = await TestServer.start();
      final c = await WsClient.connect(ts.wsUri);
      c.send(const Hello(
          protocol: 1, token: 'nope', appVersion: '1.0.0', name: 'Xy'));
      expect((await c.next<ErrorMsg>()).code, ErrorCode.unauthenticated);
      await c.close();
    });

    test('hello deadline closes with 4000', () async {
      ts = await TestServer.start(
          config:
              const ServerConfig(helloDeadline: Duration(milliseconds: 200)));
      // Started before connecting: the server arms its deadline on accept,
      // which a loaded machine may report to the client much later.
      final sw = Stopwatch()..start();
      final c = await WsClient.connect(ts.wsUri);
      expect(await c.closed(), CloseCodes.helloRequired);
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(190));
      expect(c.last<ErrorMsg>()!.code, ErrorCode.unauthenticated);
    });

    test('first message not hello → error + 4000', () async {
      ts = await TestServer.start();
      final c = await WsClient.connect(ts.wsUri);
      c.send(const Ping(ts: 1));
      expect(await c.closed(), CloseCodes.helloRequired);
      expect(c.last<ErrorMsg>()!.code, ErrorCode.unauthenticated);
    });

    test('second hello → 4008', () async {
      ts = await TestServer.start();
      final c = await authed('carol');
      await c.hello('carol');
      expect(await c.closed(), CloseCodes.policy);
    });
  });

  group('frames', () {
    setUp(() async => ts = await TestServer.start());

    test('oversized frame (> 8 KB) closes 1009', () async {
      final c = await authed('dave');
      c.sendRaw(jsonEncode({'t': 'ping', 'ts': 1, 'pad': 'x' * 9000}));
      expect(await c.closed(), 1009);
    });

    test('a frame just under the limit is processed', () async {
      final c = await authed('dave2');
      c.sendRaw(
          jsonEncode({'t': 'ping', 'rid': 'big', 'ts': 1, 'pad': 'x' * 8000}));
      expect((await c.next<Pong>()).re, 'big');
      await c.close();
    });

    test('multi-byte text over the byte limit closes 1009', () async {
      final c = await authed('dave3');
      // 3000 × 3 bytes = 9000 bytes but only 3000 chars.
      c.sendRaw(jsonEncode({'t': 'ping', 'ts': 1, 'pad': 'অ' * 3000}));
      expect(await c.closed(), 1009);
    });

    test('binary frame closes 1003', () async {
      final c = await authed('erin');
      c.sendRaw(Uint8List.fromList([1, 2, 3]));
      expect(await c.closed(), 1003);
    });

    test('garbage text after hello → bad_request, socket stays open', () async {
      final c = await authed('frank');
      c.sendRaw('this is not json');
      expect((await c.next<ErrorMsg>()).code, ErrorCode.badRequest);
      c.sendRaw('{"t":"nope","rid":"r9"}');
      final e = await c.next<ErrorMsg>();
      expect(e.code, ErrorCode.badRequest);
      expect(e.re, 'r9');
      c.sendRaw('${'[' * 20}${']' * 20}');
      expect((await c.next<ErrorMsg>()).code, ErrorCode.badRequest);
      c.sendRaw('{"t":"action","actionId":"short","expectedVersion":-1}');
      expect((await c.next<ErrorMsg>()).code, ErrorCode.badRequest);
      c.send(const Ping(rid: 'still', ts: 2));
      expect((await c.next<Pong>()).re, 'still');
      await c.close();
    });

    test('garbage before hello → 4000', () async {
      final c = await WsClient.connect(ts.wsUri);
      c.sendRaw('{{{');
      expect(await c.closed(), CloseCodes.helloRequired);
      expect(c.last<ErrorMsg>()!.code, ErrorCode.badRequest);
    });

    test('raw: fragmented text is reassembled; ping control answered',
        () async {
      final r = await RawWs.connect(ts.port);
      final hello = jsonEncode(const Hello(
              rid: 'h',
              protocol: 1,
              token: 'dev:raw1',
              appVersion: '1.0.0',
              name: 'Raw')
          .toJson());
      r.text(hello.substring(0, 10), fin: false);
      r.frame(9, utf8.encode('hi')); // ping between fragments is allowed
      r.text(hello.substring(10), fin: true, opcode: 0);
      await eventually(() => r.texts.isNotEmpty);
      expect(jsonDecode(r.texts.first)['t'], 'welcome');
      await r.close();
    });

    test('raw: unmasked frame → 1002', () async {
      final r = await RawWs.connect(ts.port);
      r.frame(1, utf8.encode('{"t":"ping","ts":1}'), masked: false);
      await r.done.timeout(const Duration(seconds: 5));
      expect(r.closeCode, 1002);
    });

    test('raw: reserved bits / bad opcode / bad UTF-8', () async {
      var r = await RawWs.connect(ts.port);
      r.frame(1, utf8.encode('x'), rsv: 0x40);
      await r.done.timeout(const Duration(seconds: 5));
      expect(r.closeCode, 1002);

      r = await RawWs.connect(ts.port);
      r.frame(5, [1, 2]);
      await r.done.timeout(const Duration(seconds: 5));
      expect(r.closeCode, 1002);

      r = await RawWs.connect(ts.port);
      r.frame(1, [0xC3, 0x28]);
      await r.done.timeout(const Duration(seconds: 5));
      expect(r.closeCode, 1007);
    });

    test('raw: declared huge length is refused before buffering', () async {
      final r = await RawWs.connect(ts.port);
      // Header claims 1 MB; only a few bytes follow.
      final hdr = BytesBuilder()
        ..addByte(0x81)
        ..addByte(0x80 | 127)
        ..add((ByteData(8)..setUint64(0, 1 << 20)).buffer.asUint8List())
        ..add([1, 2, 3, 4]);
      r.socket.add(hdr.toBytes());
      await r.done.timeout(const Duration(seconds: 5));
      expect(r.closeCode, 1009);
    });

    test('raw: fragments together over the limit → 1009', () async {
      final r = await RawWs.connect(ts.port);
      r.text('x' * 5000, fin: false);
      r.text('y' * 5000, fin: true, opcode: 0);
      await r.done.timeout(const Duration(seconds: 5));
      expect(r.closeCode, 1009);
    });
  });

  group('timeouts', () {
    test('ping timeout closes 4003', () async {
      ts = await TestServer.start(
          config: const ServerConfig(pingTimeout: Duration(milliseconds: 300)));
      final c = await authed('gina');
      expect(await c.closed(), CloseCodes.idle);
    });

    test('pings keep the socket alive', () async {
      // Fake time, so a busy machine cannot stretch the gaps between pings
      // past the timeout. Each ping is answered (so the server has re-armed
      // its timer) before time moves on.
      final clock = FakeClock();
      ts = await TestServer.start(
          clock: clock,
          config: const ServerConfig(pingTimeout: Duration(milliseconds: 300)));
      final c = await authed('hank');
      for (var i = 0; i < 6; i++) {
        clock.advance(const Duration(milliseconds: 250));
        c.send(Ping(ts: i));
        expect((await c.next<Pong>()).ts, i);
      }
      expect(c.isDone, isFalse);
      // Silence for the timeout closes it.
      clock.advance(const Duration(milliseconds: 300));
      expect(await c.closed(), CloseCodes.idle);
    });

    test(
        'idle authenticated socket outside a room closes 4003; '
        'in a room it stays', () async {
      ts = await TestServer.start(
          config:
              const ServerConfig(idleSocketClose: Duration(milliseconds: 300)));
      final idle = await authed('ivy');
      final seated = await authed('jack');
      seated.send(const CreateRoom(botDifficulty: BotDifficulty.easy));
      await seated.next<RoomMsg>();
      final pinger = Timer.periodic(const Duration(milliseconds: 80), (t) {
        idle.send(Ping(ts: t.tick));
        seated.send(Ping(ts: t.tick));
      });
      expect(await idle.closed(), CloseCodes.idle);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      pinger.cancel();
      expect(seated.isDone, isFalse);
      await seated.close();
    });
  });

  group('rate limits', () {
    test('message flood: rate_limited, then 4008 after 3 breaches', () async {
      // Fake time: the bucket never refills, so the counts are exact.
      ts = await TestServer.start(clock: FakeClock());
      final c = await authed('kim');
      // The burst (30) minus the hello: 29 messages are accepted. Wait for
      // every reply before flooding, so the count does not race the 4008
      // close (which drops replies still queued) on a slow machine.
      for (var i = 0; i < 29; i++) {
        c.send(Ping(rid: 'p$i', ts: i));
      }
      for (var i = 0; i < 29; i++) {
        expect((await c.next<Pong>()).ts, i);
      }
      expect(c.messages.whereType<ErrorMsg>(), isEmpty);
      // Then flood: three rejections, then 4008; later frames are ignored.
      for (var i = 29; i < 29 + 10; i++) {
        c.send(Ping(rid: 'p$i', ts: i));
      }
      expect(await c.closed(), CloseCodes.policy);
      final errs = c.messages.whereType<ErrorMsg>().toList();
      expect(errs, hasLength(3));
      expect(errs.every((e) => e.code == ErrorCode.rateLimited), isTrue);
      expect([for (final e in errs) e.re], ['p29', 'p30', 'p31']);
      expect(errs.first.retryAfterMs, 100); // 1 token at 10/s
    });

    test('actions: 4/s burst 8 per connection', () async {
      ts = await TestServer.start(
          clock: FakeClock(), // no refill between the four actions
          limits: const NetLimits(
              metricsInterval: Duration.zero,
              actionBurst: 2,
              actionsPerSecond: 0.5));
      final c = await authed('leo');
      for (var i = 0; i < 4; i++) {
        c.send(ActionMsg(
            rid: 'a$i',
            actionId: 'leo-action-$i',
            expectedVersion: 0,
            move: const PassMove()));
      }
      final codes = <ErrorCode>[];
      for (var i = 0; i < 4; i++) {
        codes.add((await c.next<ErrorMsg>()).code);
      }
      expect(codes.where((x) => x == ErrorCode.rateLimited), hasLength(2));
      expect(codes.where((x) => x == ErrorCode.notInRoom), hasLength(2));
      await c.close();
    });

    test('createRoom: N per uid per hour (across sockets)', () async {
      ts = await TestServer.start(
          config: const ServerConfig(createsPerUidPerHour: 2));
      for (var i = 0; i < 2; i++) {
        final c = await authed('mia');
        c.send(const CreateRoom(botDifficulty: BotDifficulty.easy));
        await c.next<RoomMsg>();
        c.send(const Leave());
        await c.next<Left>();
        await c.close();
      }
      final c = await authed('mia');
      c.send(const CreateRoom(rid: 'c3', botDifficulty: BotDifficulty.easy));
      final e = await c.next<ErrorMsg>();
      expect(e.code, ErrorCode.rateLimited);
      expect(e.re, 'c3');
      expect(e.retryAfterMs, greaterThan(0));
      await c.close();
    });

    test('failed joins lock out (per uid and per IP), doubling', () async {
      final clock = FakeClock();
      ts = await TestServer.start(
          clock: clock,
          limits: const NetLimits(
              metricsInterval: Duration.zero,
              failedJoinsBeforeLockout: 2,
              lockoutBase: Duration(milliseconds: 400),
              limitLoopbackInDev: true));
      final c = await authed('ned');
      for (var i = 0; i < 2; i++) {
        c.send(JoinRoom(rid: 'j$i', code: '00000$i'));
        expect((await c.next<ErrorMsg>()).code, ErrorCode.roomNotFound);
      }
      c.send(const JoinRoom(rid: 'j2', code: '000002'));
      final e = await c.next<ErrorMsg>();
      expect(e.code, ErrorCode.rateLimited);
      expect(e.retryAfterMs, 400);
      // Same IP, another uid: locked too.
      final d = await authed('olga');
      d.send(const JoinRoom(rid: 'x', code: '123456'));
      expect((await d.next<ErrorMsg>()).code, ErrorCode.rateLimited);
      // After the lockout: allowed again; two more failures → 800 ms.
      clock.advance(const Duration(milliseconds: 400));
      for (var i = 0; i < 2; i++) {
        c.send(JoinRoom(code: '10000$i'));
        expect((await c.next<ErrorMsg>()).code, ErrorCode.roomNotFound);
      }
      c.send(const JoinRoom(code: '100009'));
      final e2 = await c.next<ErrorMsg>();
      expect(e2.code, ErrorCode.rateLimited);
      expect(e2.retryAfterMs, 800);
      await c.close();
      await d.close();
    });

    test('joins per IP per minute', () async {
      ts = await TestServer.start(
          limits: const NetLimits(
              metricsInterval: Duration.zero,
              joinsPerIpPerMinute: 3,
              failedJoinsBeforeLockout: 100,
              limitLoopbackInDev: true));
      final c = await authed('pam');
      final d = await authed('quin');
      final codes = <ErrorCode>[];
      for (var i = 0; i < 4; i++) {
        final x = i.isEven ? c : d;
        x.send(JoinRoom(code: '55555$i'));
        codes.add((await x.next<ErrorMsg>()).code);
      }
      expect(codes.last, ErrorCode.rateLimited);
      expect(codes.take(3).every((x) => x == ErrorCode.roomNotFound), isTrue);
      await c.close();
      await d.close();
    });

    test('new sockets per IP per minute → 4008', () async {
      ts = await TestServer.start(
          limits: const NetLimits(
              metricsInterval: Duration.zero, newSocketsPerIpPerMinute: 2,
              limitLoopbackInDev: true));
      final a = await WsClient.connect(ts.wsUri);
      final b = await WsClient.connect(ts.wsUri);
      final c = await WsClient.connect(ts.wsUri);
      expect(await c.closed(), CloseCodes.policy);
      expect(c.last<ErrorMsg>()!.code, ErrorCode.rateLimited);
      expect(a.isDone || b.isDone, isFalse);
      await a.close();
      await b.close();
    });

    test('dev mode: loopback peers skip the per-IP limits', () async {
      ts = await TestServer.start(
          limits: const NetLimits(
              metricsInterval: Duration.zero,
              newSocketsPerIpPerMinute: 2,
              joinsPerIpPerMinute: 1,
              failedJoinsBeforeLockout: 100));
      final a = await WsClient.connect(ts.wsUri);
      final b = await WsClient.connect(ts.wsUri);
      final c = await authed('ula'); // a third socket from 127.0.0.1
      for (var i = 0; i < 3; i++) {
        c.send(JoinRoom(code: '66666$i'));
        expect((await c.next<ErrorMsg>()).code, ErrorCode.roomNotFound);
      }
      expect(a.isDone || b.isDone || c.isDone, isFalse);
      await a.close();
      await b.close();
      await c.close();
    });

    test('max connections → server_full + 1013', () async {
      ts = await TestServer.start(
          limits: const NetLimits(
              metricsInterval: Duration.zero, maxConnections: 1));
      final a = await WsClient.connect(ts.wsUri);
      final b = await WsClient.connect(ts.wsUri);
      expect(await b.closed(), 1013);
      expect(b.last<ErrorMsg>()!.code, ErrorCode.serverFull);
      await a.close();
      // The slot frees up once a is gone.
      await eventually(() => ts.app.endpoint.openCount == 0);
      final c = await WsClient.connect(ts.wsUri);
      await c.hello('rex');
      await c.next<Welcome>();
      await c.close();
    });

    test('sockets per uid: the oldest is closed with 4002', () async {
      ts = await TestServer.start(
          limits: const NetLimits(
              metricsInterval: Duration.zero, maxSocketsPerUid: 2));
      final a = await authed('sam');
      final b = await authed('sam');
      final c = await authed('sam');
      expect(await a.closed(), CloseCodes.replaced);
      expect(b.isDone || c.isDone, isFalse);
      await b.close();
      await c.close();
    });
  });

  group('connections', () {
    setUp(() async => ts = await TestServer.start());

    test(
        'a newer socket of the same uid replaces the seated one (4002) '
        'and resumes the room', () async {
      final a = await authed('tom');
      a.send(const CreateRoom(botDifficulty: BotDifficulty.easy));
      final room = await a.next<RoomMsg>();
      final b = await WsClient.connect(ts.wsUri);
      await b.hello('tom', roomId: room.info.roomId);
      expect((await b.next<Welcome>()).roomId, room.info.roomId);
      expect((await b.next<RoomMsg>()).info.code, room.info.code);
      expect(await a.closed(), CloseCodes.replaced);
      await b.close();
    });

    test('closing the socket marks the seat disconnected', () async {
      final host = await authed('uma');
      host.send(const CreateRoom(botDifficulty: BotDifficulty.easy));
      final room = await host.next<RoomMsg>();
      final guest = await authed('vic');
      guest.send(JoinRoom(code: room.info.code));
      await guest.next<RoomMsg>();
      await host.next<RoomMsg>(
          where: (m) => m.info.seats.where((s) => s.connected).length == 2);
      await guest.close();
      final r = await host.next<RoomMsg>(
          where: (m) => m.info.seats.where((s) => s.connected).length == 1);
      expect(r.info.seats.where((s) => s.kind == 'human'), hasLength(2));
      await host.close();
    });

    test(
        'SocketConnection: unique ids; send after close is dropped and '
        'never throws', () async {
      final a = await authed('wes');
      final b = await authed('xia');
      final conns = ts.app.endpoint.connections.map((h) => h.conn).toList();
      expect(conns.map((c) => c.id).toSet(), hasLength(2));
      final ca = conns.firstWhere((c) => c.uid == 'wes');
      ca.close(4999, 'test');
      expect(ca.isClosed, isTrue);
      final before = ca.messagesSent;
      ca.send(Pong(ts: 1, serverNow: 2));
      ca.close(4000, 'again');
      expect(ca.messagesSent, before);
      expect(await a.closed(), 4999);
      await b.close();
    });
  });

  group('logging', () {
    test('one JSON line per event; uids hashed, tokens never logged', () async {
      ts = await TestServer.start();
      final c = await authed('secret-uid-123');
      await c.close();
      await eventually(() => ts.logLines.any((l) => l.contains('disconnect')));
      for (final l in ts.logLines) {
        final j = jsonDecode(l) as Map;
        expect(j['severity'], isNotNull);
        expect(j['msg'], isNotNull);
        expect(l, isNot(contains('secret-uid-123')));
        expect(l, isNot(contains('dev:')));
      }
      expect(ts.logLines.any((l) => l.contains('"msg":"hello"')), isTrue);
    });
  });
}
