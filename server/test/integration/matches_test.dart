import 'dart:async';
import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

import '../net/support.dart';

/// Four-client integration over real sockets (server.md §9.3).
void main() {
  /// Seats [players] in one room (players[0] hosts), readies everyone and
  /// starts. Returns the roomId.
  Future<String> seatAndStart(List<WsPlayer> players,
      {BotDifficulty d = BotDifficulty.easy}) async {
    final host = players.first;
    host.send(CreateRoom(rid: 'c', botDifficulty: d));
    await host.until(() => host.lastRoom != null);
    final code = host.lastRoom!.info.code;
    for (final p in players.skip(1)) {
      p.send(JoinRoom(code: code));
      await p.until(() => p.lastRoom != null);
      p.send(const Ready(ready: true));
    }
    await host.until(() =>
        host.lastRoom!.info.seats
            .where((s) => s.kind == 'human' && s.ready)
            .length ==
        players.length);
    host.send(const Start());
    return host.lastRoom!.info.roomId;
  }

  bool matchOver(WsPlayer p, {int matchNo = 1}) =>
      p.lastState?.view.phase == Phase.matchEnd &&
      (p.lastRoom?.info.matchNo ?? 0) >= matchNo;

  Future<List<WsPlayer>> connectAll(TestServer ts, int n, int seed,
      {double resend = 0,
      Uri Function(int i)? uri,
      void Function(WsPlayer p)? drop}) async {
    final rng = Random(seed);
    final ps = [
      for (var i = 0; i < n; i++)
        WsPlayer(
          uid: 's$seed-u$i',
          rng: Random(rng.nextInt(1 << 30)),
          uriFor: uri == null ? () => ts.wsUri : () => uri(i),
          resendProbability: resend,
          dropAfterSend: drop,
        )
    ];
    for (final p in ps) {
      await p.connect();
      await p.until(() => p.client!.messages.whereType<Welcome>().isNotEmpty);
    }
    return ps;
  }

  /// No action id applied twice; every human action in the log was sent by
  /// that seat's player.
  Future<void> checkLog(TestServer ts, String roomId, List<WsPlayer> ps,
      {RoomStore? store}) async {
    final log = await (store ?? ts.app.store).loadActions(roomId);
    final human = log.where((a) => a.source == 'human').toList();
    final ids = human.map((a) => a.actionId).toList();
    expect(ids.toSet().length, ids.length, reason: 'an action applied twice');
    final sent = {for (final p in ps) ...p.sentActionIds};
    expect(sent.containsAll(ids), isTrue);
    // Versions in the log are strictly increasing per match.
    final byMatch = <int, List<int>>{};
    for (final a in log) {
      byMatch.putIfAbsent(a.matchNo, () => []).add(a.stateVersion);
    }
    for (final vs in byMatch.values) {
      for (var i = 1; i < vs.length; i++) {
        expect(vs[i], vs[i - 1] + 1, reason: 'version gap/repeat in log');
      }
    }
  }

  void checkClean(TestServer ts, List<WsPlayer> ps) {
    expect(ts.auditor.violations, isEmpty);
    for (final p in ps) {
      for (final c in p.history) {
        expect(c.badFrames, isEmpty, reason: p.uid);
      }
      expect(p.versionRegressions, 0, reason: p.uid);
      expect(p.errors.where((e) => e == 'internal'), isEmpty);
    }
  }

  test(
      '4 humans: full match, rematch, then all leave → room closed '
      '(duplicate sends, privacy audit on socket traffic)', () async {
    final ts = await TestServer.start(limits: fastClientLimits, seed: 11);
    final ps = await connectAll(ts, 4, 11, resend: 0.1);
    final roomId = await seatAndStart(ps);
    await ps.first.until(() => ps.every(matchOver),
        timeout: const Duration(seconds: 120));

    // Rematch: after a match `ready` is everyone's vote, the host's too.
    for (final p in ps) {
      p.send(const Ready(ready: true));
    }
    final host = ps.first;
    await host.until(() =>
        host.lastRoom!.info.seats.where((s) => s.ready).length == 4 &&
        host.lastRoom!.info.status == 'lobby');
    host.send(const Start());
    await host.until(() => ps.every((p) => matchOver(p, matchNo: 2)),
        timeout: const Duration(seconds: 120));

    for (final p in ps) {
      p.send(const Leave());
      await p.until(() => p.client!.messages.whereType<Left>().isNotEmpty);
    }
    await eventually(() => ts.registry.openRoomCount == 0);
    final row = await ts.app.store.loadRoom(roomId);
    expect(row!.status, 'closed');

    await checkLog(ts, roomId, ps);
    checkClean(ts, ps);
    expect(ps.fold<int>(0, (n, p) => n + p.duplicates), greaterThan(0));
    expect(ts.auditor.statesChecked, greaterThan(100));
    for (final p in ps) {
      await p.stop();
    }
    await ts.stop();
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('privacy scan over sockets: 8 full matches, 1–4 humans + bots',
      () async {
    var states = 0;
    for (var seed = 1; seed <= 8; seed++) {
      final ts = await TestServer.start(limits: fastClientLimits, seed: seed);
      final humans = 1 + seed % 4;
      final ps = await connectAll(ts, humans, 100 + seed, resend: 0.1);
      final roomId = await seatAndStart(ps,
          d: seed.isEven ? BotDifficulty.hard : BotDifficulty.easy);
      await ps.first.until(() => ps.every(matchOver),
          timeout: const Duration(seconds: 120));
      await checkLog(ts, roomId, ps);
      checkClean(ts, ps);
      states += ts.auditor.statesChecked;
      for (final p in ps) {
        await p.stop();
      }
      await ts.stop();
    }
    expect(states, greaterThan(500));
  }, timeout: const Timeout(Duration(minutes: 6)));

  test(
      'forced socket drops (incl. between action and actionResult): '
      'reconnect with hello{roomId}, resend, no double-apply', () async {
    var resent = 0, duplicates = 0;
    for (var seed = 21; seed <= 24; seed++) {
      final ts = await TestServer.start(limits: fastClientLimits, seed: seed);
      final proxies = [
        for (var i = 0; i < 4; i++) await TcpProxy.start(ts.port)
      ];
      final dropRng = Random(seed);
      final ps = await connectAll(ts, 4, seed,
          resend: 0.05,
          uri: (i) => proxies[i].wsUri,
          drop: (p) {
            // Every 6th action of each player is followed by a drop, plus
            // random ones. The chaos timer and the shared RNG make the
            // random count depend on timing; the fixed share alone gives a
            // short match (~20 actions a player) about a dozen drops.
            if (p.sentActionIds.length % 6 == 0 ||
                dropRng.nextDouble() < 0.08) {
              proxies[int.parse(p.uid.split('-u').last)].severAll();
            }
          });
      final roomId = await seatAndStart(ps);
      // Random drops at arbitrary moments too.
      final chaos = Timer.periodic(const Duration(milliseconds: 37), (_) {
        if (dropRng.nextDouble() < 0.1) {
          proxies[dropRng.nextInt(4)].severAll();
        }
      });
      await ps.first.until(() => ps.every(matchOver),
          timeout: const Duration(seconds: 180));
      chaos.cancel();

      final severed = proxies.fold<int>(0, (n, x) => n + x.severed);
      expect(severed, greaterThan(5));
      expect(ps.fold<int>(0, (n, p) => n + p.connects), greaterThan(4));
      await checkLog(ts, roomId, ps);
      checkClean(ts, ps);
      for (final p in ps) {
        await p.stop();
      }
      for (final x in proxies) {
        await x.close();
      }
      resent += ps.fold<int>(0, (n, p) => n + p.resentPending);
      duplicates += ps.fold<int>(0, (n, p) => n + p.duplicates);
      await ts.stop();
    }
    // Some drops hit between an action and its result: the resend was
    // either applied once or answered as a duplicate.
    expect(resent, greaterThan(0));
    expect(duplicates, greaterThan(0));
  }, timeout: const Timeout(Duration(minutes: 6)));

  test(
      'server restart (SIGTERM path): serverRestarting + 1012, clients '
      'resume on server B with the same store; version continues; dedupe '
      'survives', () async {
    final store = InMemoryRoomStore();
    final a = await TestServer.start(
        limits: fastClientLimits, store: store, seed: 31);
    // Clients connect through a proxy so the URL survives the switch.
    final proxy = await TcpProxy.start(a.port);
    final ps = await connectAll(a, 4, 31, uri: (_) => proxy.wsUri);
    final roomId = await seatAndStart(ps);
    await ps.first
        .until(() => ps.every((p) => (p.lastState?.stateVersion ?? 0) >= 20));
    final before = a.registry.actors.single.room.match!.state.stateVersion;

    await a.stop(closeStore: false);
    for (final p in ps) {
      final first = p.history.first;
      expect(first.closeCode, CloseCodes.restart);
      expect(first.messages.whereType<ServerRestarting>().single.retryAfterMs,
          1000);
    }
    // Server B on the same store; the proxy now points at B.
    final b = await TestServer.start(
        limits: fastClientLimits, store: store, seed: 32);
    proxy.targetPort = b.port;
    await ps.first.until(
        () => ps.every((p) => (p.lastState?.stateVersion ?? 0) > before + 4),
        timeout: const Duration(seconds: 60));
    expect(b.registry.actors.single.roomId, roomId);

    // A re-sent accepted action is a duplicate on B.
    final p0 = ps.first;
    final old = p0.lastAccepted!;
    final dupsBefore = p0.duplicates;
    await p0.until(() => p0.pending == null);
    p0.send(old);
    await p0.until(() => p0.duplicates > dupsBefore);

    await ps.first.until(() => ps.every(matchOver),
        timeout: const Duration(seconds: 120));
    await checkLog(b, roomId, ps, store: store);
    checkClean(b, ps);
    expect(a.auditor.violations, isEmpty);
    for (final p in ps) {
      await p.stop();
    }
    await proxy.close();
    await b.stop();
  }, timeout: const Timeout(Duration(minutes: 4)));

  test('shutdown with idle and mid-handshake sockets finishes in time',
      () async {
    final ts = await TestServer.start();
    final uri = ts.wsUri;
    final idle = await WsClient.connect(uri); // never says hello
    final authed = await WsClient.connect(ts.wsUri);
    await authed.hello('zed');
    await authed.next<Welcome>();
    final sw = Stopwatch()..start();
    await ts.stop();
    expect(sw.elapsed, lessThan(const Duration(seconds: 6)));
    expect(await idle.closed(), CloseCodes.restart);
    expect(await authed.closed(), CloseCodes.restart);
    expect(authed.last<ServerRestarting>(), isNotNull);
    // No new sockets after shutdown.
    await expectLater(WsClient.connect(uri), throwsA(anything));
  });
}
