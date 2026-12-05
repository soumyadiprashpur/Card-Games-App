// RoomSocket unit tests: backoff maths, and close-code / heartbeat handling
// against a tiny scripted WebSocket server (dart:io).
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/online/room_socket.dart';

/// Accepts sockets, answers `hello` with `welcome`, then runs [script].
class ScriptedServer {
  ScriptedServer._(this._http);

  final HttpServer _http;
  final List<Map<String, Object?>> received = [];
  int connections = 0;
  bool answerPings = true;

  /// Called after the welcome for connection number `n` (1-based).
  void Function(WebSocket ws, int n)? afterWelcome;

  Uri get uri => Uri.parse('ws://127.0.0.1:${_http.port}/ws');

  static Future<ScriptedServer> start() async {
    final s = ScriptedServer._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    s._http.listen((req) async {
      final ws = await WebSocketTransformer.upgrade(req);
      final n = ++s.connections;
      ws.listen((data) {
        final j = (jsonDecode(data as String) as Map).cast<String, Object?>();
        s.received.add(j);
        if (j['t'] == 'hello') {
          ws.add(
            jsonEncode({
              't': 'welcome',
              're': j['rid'],
              'uid': 'u1',
              'name': j['name'],
              'serverNow': DateTime.now().millisecondsSinceEpoch + 5000,
              'protocol': 1,
            }),
          );
          s.afterWelcome?.call(ws, n);
        } else if (j['t'] == 'ping' && s.answerPings) {
          ws.add(
            jsonEncode({
              't': 'pong',
              're': j['rid'],
              'ts': j['ts'],
              'serverNow': DateTime.now().millisecondsSinceEpoch + 5000,
            }),
          );
        }
      });
    });
    return s;
  }

  Future<void> close() => _http.close(force: true);
}

RoomSocket socketFor(
  Uri uri, {
  Duration ping = const Duration(seconds: 10),
  ResumeInfo Function()? resume,
}) => RoomSocket(
  url: uri,
  tokens: DevTokenSource(() => 'u1'),
  appVersion: '1.0.0+1',
  displayName: () => 'Rahul',
  resume: resume,
  backoff: const BackoffPolicy(
    initial: Duration(milliseconds: 20),
    max: Duration(milliseconds: 100),
  ),
  pingInterval: ping,
);

Future<void> waitUntil(bool Function() ok, {int ms = 5000}) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('condition never held');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  group('BackoffPolicy', () {
    const p = BackoffPolicy();

    test('0.5 s doubling to a 15 s cap', () {
      expect(
        [for (var i = 0; i < 8; i++) p.base(i).inMilliseconds],
        [
          500, 1000, 2000, 4000, 8000, 15000, 15000, 15000, //
        ],
      );
      expect(p.base(1000).inMilliseconds, 15000);
    });

    test('jitter stays within ±30 % and varies', () {
      final r = Random(7);
      for (var a = 0; a < 10; a++) {
        final base = p.base(a).inMilliseconds;
        final seen = <int>{};
        for (var i = 0; i < 200; i++) {
          final d = p.delay(a, r).inMilliseconds;
          expect(
            d,
            inInclusiveRange((base * 0.7).floor(), (base * 1.3).ceil()),
          );
          seen.add(d);
        }
        expect(seen.length, greaterThan(10));
      }
    });
  });

  group('RoomSocket', () {
    late ScriptedServer server;
    setUp(() async => server = await ScriptedServer.start());
    tearDown(() => server.close());

    test('hello carries token, version, name and the resume room', () async {
      final s = socketFor(
        server.uri,
        resume: () =>
            const ResumeInfo(roomId: 'r_aaaaaaaaaaaaaaaaaaaa', lastVersion: 7),
      );
      final welcome = s.messages.firstWhere((m) => m is WelcomeMsg);
      s.start();
      await welcome;
      expect(s.status, ConnectionStatus.online);
      final hello = server.received.first;
      expect(hello, {
        't': 'hello',
        'rid': helloRid,
        'protocol': 1,
        'token': 'dev:u1',
        'appVersion': '1.0.0+1',
        'name': 'Rahul',
        'roomId': 'r_aaaaaaaaaaaaaaaaaaaa',
        'lastVersion': 7,
      });
      // Clock offset from serverNow (server is 5 s ahead here).
      expect(s.clockOffsetMs, inInclusiveRange(4000, 6000));
      // Requests get ids; nothing is sent while offline.
      expect(s.send(const StartMsg()), 'c1');
      await s.stop();
      expect(s.status, ConnectionStatus.stopped);
      expect(s.send(const StartMsg()), isNull);
      await s.dispose();
    });

    for (final code in [4000, 4001, 4003, 4008, 1000, 1001]) {
      test('close $code reconnects and says hello again', () async {
        server.afterWelcome = (ws, n) {
          if (n == 1) ws.close(code, 'bye');
        };
        final s = socketFor(server.uri);
        final statuses = <ConnectionStatus>[];
        s.statusChanges.listen(statuses.add);
        s.start();
        await waitUntil(
          () => server.connections == 2 && s.status == ConnectionStatus.online,
        );
        expect(s.lastCloseCode, code);
        expect(
          statuses,
          containsAllInOrder([
            ConnectionStatus.connecting,
            ConnectionStatus.online,
            ConnectionStatus.reconnecting,
            ConnectionStatus.online,
          ]),
        );
        expect(server.received.where((m) => m['t'] == 'hello').length, 2);
        expect(s.attempt, 0); // Reset by the welcome.
        await s.dispose();
      });
    }

    test('close 4002 (replaced) stops without reconnecting', () async {
      server.afterWelcome = (ws, n) => ws.close(4002, 'replaced');
      final s = socketFor(server.uri);
      s.start();
      await waitUntil(() => s.status == ConnectionStatus.replaced);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(server.connections, 1);
      s.reconnectNow(); // Ignored in a terminal state.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(server.connections, 1);
      await s.dispose();
    });

    test('two missed pongs force a reconnect', () async {
      server.answerPings = false;
      final s = socketFor(server.uri, ping: const Duration(milliseconds: 60));
      s.start();
      await waitUntil(() => server.connections >= 2, ms: 3000);
      final pings = server.received.where((m) => m['t'] == 'ping').length;
      expect(pings, greaterThanOrEqualTo(2));
      await s.dispose();
    });

    test('pongs keep the socket and measure the round trip', () async {
      final s = socketFor(server.uri, ping: const Duration(milliseconds: 40));
      s.start();
      await waitUntil(() => s.rtt != null);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(server.connections, 1);
      expect(s.status, ConnectionStatus.online);
      await s.dispose();
    });

    test('an unreachable server is retried with backoff', () async {
      final port = server.uri.port;
      await server.close();
      final s = socketFor(Uri.parse('ws://127.0.0.1:$port/ws'));
      s.start();
      await waitUntil(() => s.connectCount >= 3);
      expect(s.status, ConnectionStatus.reconnecting);
      expect(s.attempt, greaterThanOrEqualTo(2));
      await s.dispose();
    });

    test('upgrade_required is terminal', () async {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var n = 0;
      http.listen((req) async {
        n++;
        final ws = await WebSocketTransformer.upgrade(req);
        ws.listen((d) {
          ws.add(
            jsonEncode({
              't': 'error',
              're': helloRid,
              'code': 'upgrade_required',
              'message': 'Please update the app.',
              'retryable': false,
              'minAppVersion': '9.0.0',
            }),
          );
        });
      });
      final s = socketFor(Uri.parse('ws://127.0.0.1:${http.port}/ws'));
      s.start();
      await waitUntil(() => s.status == ConnectionStatus.upgradeRequired);
      expect(s.minAppVersion, '9.0.0');
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(n, 1);
      await s.dispose();
      await http.close(force: true);
    });

    test('a refused token is refreshed once, then auth fails', () async {
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var n = 0;
      http.listen((req) async {
        n++;
        final ws = await WebSocketTransformer.upgrade(req);
        ws.listen((d) {
          ws.add(
            jsonEncode({
              't': 'error',
              're': helloRid,
              'code': 'unauthenticated',
              'message': 'Bad token.',
              'retryable': false,
            }),
          );
        });
      });
      final tokens = _CountingTokens();
      final s = RoomSocket(
        url: Uri.parse('ws://127.0.0.1:${http.port}/ws'),
        tokens: tokens,
        appVersion: '1.0.0+1',
        displayName: () => 'Rahul',
        backoff: const BackoffPolicy(initial: Duration(milliseconds: 10)),
      );
      s.start();
      await waitUntil(() => s.status == ConnectionStatus.authFailed);
      expect(n, 2);
      expect(tokens.refreshes, 1);
      await s.dispose();
      await http.close(force: true);
    });
  });
}

class _CountingTokens implements TokenSource {
  int refreshes = 0;
  @override
  Future<String> token({bool refresh = false}) async {
    if (refresh) refreshes++;
    return 'dev:u1';
  }
}
