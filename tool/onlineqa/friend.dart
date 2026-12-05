// Headless "friend" for end-to-end online tests against a running server.
//
// Run from the repo root with the server package's package config:
//   C:\src\flutter\bin\dart --packages=server/.dart_tool/package_config.json \
//     tool/onlineqa/friend.dart --uid f1 --name Asha --code ABCD12
//
// Options:
//   --url ws://127.0.0.1:8080/ws   server
//   --uid <id>                     dev uid (token dev:<uid>)
//   --name <name>                  display name
//   --code <code>                  room code to join (omit to resume an open room)
//   --seat <0-3>                   preferred seat when joining
//   --no-ready                     do not set ready in the lobby
//   --delay <ms>                   think time before each move (default 600)
//   --create                       create a room (Hard bots) and start it (smoke test)
//   --bid                          bid when possible (default: always pass)
//   --ack-delay <ms>               wait before acking a hand result (default 0)
//   --min-humans <n>               with --create: start only once n humans
//                                  sit and all are ready (default 1)
//   --no-start                     with --create: never send start (lobby tests)
//   --skip-vote <yes|no|none>      answer an open Skip vote after --delay
//                                  (default none: never vote)
//   --leave-after <s>              send leaveRoom this many seconds after
//                                  joining/creating (host-change tests)
//
// Behaviour: joins, sets ready, plays a random legal move on its turn
// (passes in the auction unless --bid), acks every hand end, and on a drop
// reconnects with hello{roomId} (server restarts included). Exits 0 when
// the match ends. Logs one line per interesting event to stdout.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:engine_29/engine_29.dart';
import 'package:web_socket_channel/io.dart';

late String url, uid, name;
String? code;
int? seatPref;
bool ready = true, bid = false, create = false, started = false, noStart = false;
int delayMs = 600;
int ackDelayMs = 0;
int minHumans = 1;
int? leaveAfterS;
bool leaveScheduled = false;
int scheduledVer = -1;
String skipVote = 'none';
int skipVotedVer = -1;
final rng = Random();
String? roomId;
IOWebSocketChannel? ch;
int actionNo = 0;
int lastActed = -1;
final acked = <int>{};
bool done = false;
bool joined = false;
final tag = Random().nextInt(1 << 30).toRadixString(36);

void log(String s) =>
    stdout.writeln('${DateTime.now().toIso8601String().substring(11, 23)} [$name] $s');

void send(ClientMsg m) {
  try {
    ch?.sink.add(jsonEncode(m.toJson()));
  } catch (_) {}
}

Future<void> main(List<String> args) async {
  final a = <String, String>{};
  for (var i = 0; i < args.length; i++) {
    final k = args[i];
    if (k == '--no-ready') {
      ready = false;
    } else if (k == '--create') {
      create = true;
    } else if (k == '--no-start') {
      noStart = true;
    } else if (k == '--bid') {
      bid = true;
    } else if (k.startsWith('--') && i + 1 < args.length) {
      a[k.substring(2)] = args[++i];
    }
  }
  url = a['url'] ?? 'ws://127.0.0.1:8080/ws';
  uid = a['uid'] ?? 'friend1';
  name = a['name'] ?? 'Friend';
  code = a['code'];
  seatPref = a['seat'] == null ? null : int.parse(a['seat']!);
  delayMs = int.tryParse(a['delay'] ?? '') ?? 600;
  ackDelayMs = int.tryParse(a['ack-delay'] ?? '') ?? 0;
  minHumans = int.tryParse(a['min-humans'] ?? '') ?? 1;
  leaveAfterS = int.tryParse(a['leave-after'] ?? '');
  skipVote = a['skip-vote'] ?? 'none';
  final dl = DateTime.now().add(const Duration(minutes: 90));
  while (!done && DateTime.now().isBefore(dl)) {
    try {
      await runOnce();
    } catch (e) {
      log('connect failed: $e');
    }
    if (!done) await Future<void>.delayed(const Duration(seconds: 1));
  }
  log(done ? 'DONE' : 'gave up');
  exit(done ? 0 : 1);
}

Future<void> runOnce() async {
  final c = IOWebSocketChannel.connect(Uri.parse(url));
  await c.ready;
  ch = c;
  log('connected (roomId=$roomId)');
  send(Hello(
      rid: 'h',
      protocol: 1,
      token: 'dev:$uid',
      appVersion: '1.0.0',
      name: name,
      roomId: roomId));
  final closed = Completer<void>();
  // Heartbeat: the server closes sockets that do not ping (4003).
  final hb = Timer.periodic(const Duration(seconds: 10), (_) {
    if (identical(ch, c)) send(Ping(ts: DateTime.now().millisecondsSinceEpoch));
  });
  c.stream.listen((data) {
    final j = (jsonDecode(data as String) as Map).cast<String, Object?>();
    ServerMsg? m;
    try {
      m = ServerMsg.fromJson(j);
    } catch (e) {
      log('parse error $e on $data');
      return;
    }
    if (m != null) onMsg(c, m);
  }, onDone: () {
    log('socket closed (${c.closeCode} ${c.closeReason})');
    if (!closed.isCompleted) closed.complete();
  }, onError: (Object e) {
    if (!closed.isCompleted) closed.complete();
  });
  await closed.future;
  hb.cancel();
}

void onMsg(IOWebSocketChannel c, ServerMsg m) {
  switch (m) {
    case Welcome():
      log('welcome uid=${m.uid} name=${m.name} openRoom=${m.roomId}');
      if (roomId == null && m.roomId != null) {
        // Resume: reconnect with hello{roomId}.
        roomId = m.roomId;
        c.sink.close();
      } else if (roomId == null && create && !joined) {
        send(const CreateRoom(rid: 'c', botDifficulty: BotDifficulty.hard));
      } else if (roomId == null && code != null && !joined) {
        send(JoinRoom(rid: 'j', code: code!, seat: seatPref));
      }
    case RoomMsg():
      final i = m.info;
      roomId = i.roomId;
      joined = true;
      final seats = i.seats
          .map((s) =>
              '${s.seat}:${s.kind}${s.name == null ? '' : '(${s.name})'}${s.ready ? '+R' : ''}${s.connected ? '' : '-off'}${s.control == 'bot' && s.kind == 'human' ? '-BOT' : ''}')
          .join(' ');
      log('room ${i.code} status=${i.status} you=${i.youSeat} host=${i.hostPlayerId} $seats');
      if (leaveAfterS != null && !leaveScheduled) {
        leaveScheduled = true;
        Future<void>.delayed(Duration(seconds: leaveAfterS!), () {
          log('leaving room');
          send(const Leave(rid: 'l'));
          done = true;
          Future<void>.delayed(const Duration(seconds: 1), () => ch?.sink.close());
        });
      }
      final me = i.youSeat == null ? null : i.seats[i.youSeat!];
      if (i.status == 'lobby' && ready && me != null && !me.ready) {
        send(const Ready(rid: 'r', ready: true));
      }
      // --create (smoke tests only): start once every human is ready.
      if (create && !noStart && !started && i.status == 'lobby' &&
          i.seats.where((s) => s.kind == 'human').length >= minHumans &&
          i.seats.where((s) => s.kind == 'human').every((s) => s.ready || s.seat == i.youSeat)) {
        started = true;
        Future<void>.delayed(const Duration(seconds: 2), () => send(const Start(rid: 's')));
      }
    case StateMsg():
      onState(m);
    case ActionResult():
      if (!m.accepted) log('action rejected ${m.code?.wire} dup=${m.duplicate}');
    case ErrorMsg():
      log('error ${m.code.wire}: ${m.message} roomId=${m.roomId}');
      if (m.code.wire == 'already_in_room' && m.roomId != null) {
        roomId = m.roomId;
        c.sink.close();
      }
    case ServerRestarting():
      log('serverRestarting retry=${m.retryAfterMs}');
    case RoomClosed():
      log('roomClosed ${m.reason}');
      done = true;
      c.sink.close();
    case Kicked():
      log('kicked');
      done = true;
      c.sink.close();
    default:
      break;
  }
}

void onState(StateMsg s) {
  final v = s.view;
  for (final e in s.events) {
    if (e.kind == EventKind.handEnded) {
      final n = e.fields['handNumber'] as int;
      log('handEnded $n scores=${v.scores}');
      if (acked.add(n)) {
        Future<void>.delayed(Duration(milliseconds: ackDelayMs), () {
          log('handAck $n');
          send(HandAck(handNumber: n));
        });
      }
    } else if (e.kind == EventKind.matchEnded) {
      log('matchEnded winner=${v.winnerTeam} scores=${v.scores}');
      done = true;
      Future<void>.delayed(const Duration(seconds: 2), () => ch?.sink.close());
    } else if (e.kind == EventKind.seatBot ||
        e.kind == EventKind.seatReclaimed ||
        e.kind == 'trumpRevealed') {
      log('event ${e.kind} ${e.fields}');
    }
  }
  if (s.events.isEmpty) {
    lastActed = -1; // resync: our last action may have been lost
    log('resync v=${s.stateVersion} phase=${v.phase.name} hand=${v.handNumber} '
        'turn=${s.turnSeat} legal=${s.legal.length} seats=${s.seats.map((x) => '${x.seat}:${x.control}${x.connected ? '' : '-off'}').join(',')}');
  }
  final sk = s.skip;
  if (sk != null) {
    log('skip vote open $sk');
    final votes = (sk['votes'] as List?)?.cast<int>() ?? const <int>[];
    if (skipVote != 'none' && skipVotedVer != v.handNumber && !votes.contains(v.seat)) {
      skipVotedVer = v.handNumber;
      Future<void>.delayed(Duration(milliseconds: delayMs), () {
        log('skipVote ${skipVote == 'yes'}');
        send(SkipVote(rid: 'k', accept: skipVote == 'yes'));
      });
    }
  }
  // A hand that ended while we were away: ack it from lastHandResult.
  if (s.legal.isEmpty || s.stateVersion <= lastActed) return;
  // A move for this version is already scheduled (duplicate resyncs).
  if (s.stateVersion == scheduledVer) return;
  scheduledVer = s.stateVersion;
  lastActed = s.stateVersion;
  final legal = s.legal;
  Move move;
  final pass = legal.whereType<PassMove>();
  if (!bid && pass.isNotEmpty) {
    move = pass.first;
  } else {
    final nonReveal = legal.where((m) => m is! CallRevealMove).toList();
    final pool = nonReveal.isNotEmpty && rng.nextDouble() < 0.85 ? nonReveal : legal;
    move = pool[rng.nextInt(pool.length)];
  }
  final id = '$uid-$tag-${(actionNo++).toString().padLeft(6, '0')}'
      .replaceAll(RegExp(r'[^A-Za-z0-9-]'), '-');
  final ver = s.stateVersion;
  Future<void>.delayed(Duration(milliseconds: delayMs), () {
    if (lastActed != ver) return;
    log('move v=$ver ${jsonEncode(move.toJson())}');
    send(ActionMsg(rid: 'a$actionNo', actionId: id, expectedVersion: ver, move: move));
  });
}
