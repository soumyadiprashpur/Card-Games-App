import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:test/test.dart';

import '../net/support.dart';

/// Starts the real entry point (`dart run bin/server.dart`) with PORT=0 and
/// checks /healthz and a hello over the socket.
void main() {
  test('bin/server.dart boots from env, serves /healthz and /ws', () async {
    final proc = await Process.start(
      Platform.resolvedExecutable,
      ['run', 'bin/server.dart'],
      environment: {'PORT': '0', 'STORE': 'memory', 'AUTH_MODE': 'dev'},
    );
    final port = Completer<int>();
    final lines = <String>[];
    proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((l) {
      lines.add(l);
      try {
        final j = jsonDecode(l) as Map;
        if (j['msg'] == 'listening' && !port.isCompleted) {
          port.complete(j['port'] as int);
        }
      } catch (_) {}
    });
    proc.stderr.drain<void>();
    try {
      final p = await port.future.timeout(const Duration(seconds: 90));
      final http = HttpClient();
      final res = await (await http.get('127.0.0.1', p, '/healthz')).close();
      expect(res.statusCode, 200);
      await res.drain<void>();
      http.close();
      final c = await WsClient.connect(Uri.parse('ws://127.0.0.1:$p/ws'));
      await c.hello('smoke');
      expect((await c.next<Welcome>()).uid, 'smoke');
      await c.close();
    } finally {
      proc.kill();
      await proc.exitCode.timeout(const Duration(seconds: 10),
          onTimeout: () => -1);
    }
    expect(lines.every((l) => !l.contains('dev:smoke')), isTrue);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('bad env exits with code 2', () async {
    final r = await Process.run(
      Platform.resolvedExecutable,
      ['run', 'bin/server.dart'],
      environment: {'STORE': 'nonsense'},
    );
    expect(r.exitCode, 2);
    expect(r.stdout as String, contains('bad_config'));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
