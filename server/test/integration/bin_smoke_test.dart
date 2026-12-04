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

  test('bin/server.dart with STORE=sqlite: opens the file, reloads open '
      'rooms at boot, room survives a restart', () async {
    final dir = Directory.systemTemp.createTempSync('cg_bin_');
    final path = '${dir.path}/db/rooms.db';
    Future<(Process, int, List<String>)> boot() async {
      final proc = await Process.start(
        Platform.resolvedExecutable,
        ['run', 'bin/server.dart'],
        environment: {
          'PORT': '0',
          'STORE': 'sqlite',
          'SQLITE_PATH': path,
          'AUTH_MODE': 'dev',
        },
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
      return (proc, await port.future.timeout(const Duration(seconds: 90)),
          lines);
    }

    Future<void> kill(Process p) async {
      p.kill();
      await p.exitCode
          .timeout(const Duration(seconds: 10), onTimeout: () => -1);
    }

    var (proc, port, lines) = await boot();
    String roomId;
    try {
      expect(lines.any((l) => l.contains('SqliteRoomStore')), isTrue);
      expect(File(path).existsSync(), isTrue);
      final c = await WsClient.connect(Uri.parse('ws://127.0.0.1:$port/ws'));
      await c.hello('host');
      await c.next<Welcome>();
      c.send(const CreateRoom(rid: 'c', botDifficulty: BotDifficulty.easy));
      roomId = (await c.next<RoomMsg>()).info.roomId;
      await c.close();
    } finally {
      await kill(proc);
    }
    (proc, port, lines) = await boot();
    try {
      expect(
          lines.any((l) =>
              l.contains('"rooms_loaded"') && l.contains('"rooms":1')),
          isTrue,
          reason: lines.join(' | '));
      final c = await WsClient.connect(Uri.parse('ws://127.0.0.1:$port/ws'));
      await c.hello('host');
      expect((await c.next<Welcome>()).roomId, roomId);
      await c.close();
    } finally {
      await kill(proc);
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {} // Windows may hold the file briefly
    }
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
