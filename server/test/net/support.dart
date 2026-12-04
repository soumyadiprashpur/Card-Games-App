/// Shared helpers for the transport tests: a real server on port 0, a
/// WebSocket test client, an autoplaying socket player, a TCP proxy that
/// can sever connections, and a raw-frame client.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/src/net/rate_limit.dart';
import 'package:cardgame_server/src/net/server_app.dart';
import 'package:cardgame_server/src/net/ws_handler.dart';
import 'package:cardgame_server/testing.dart';
import 'package:web_socket_channel/io.dart';

/// Fast pacing for real-time socket tests.
const ServerConfig netTestConfig = ServerConfig(
  botDelay: Duration(milliseconds: 2),
  botJitter: Duration.zero,
  trickHold: Duration(milliseconds: 1),
  revealPause: Duration(milliseconds: 1),
  handPause: Duration(milliseconds: 50),
);

/// Limits for bots-speed clients (real humans are far slower).
const NetLimits fastClientLimits = NetLimits(
  metricsInterval: Duration.zero,
  messagesPerSecond: 1000,
  messageBurst: 2000,
  actionsPerSecond: 1000,
  actionBurst: 2000,
  newSocketsPerIpPerMinute: 100000,
  joinsPerIpPerMinute: 100000,
);

/// A started server plus everything a test inspects.
class TestServer {
  TestServer._(this.app, this.logLines, this.auditor);

  final ServerApp app;
  final List<String> logLines;
  final PrivacyAuditor auditor;
  int framesTapped = 0;

  int get port => app.port;
  RoomRegistry get registry => app.registry;
  Uri get wsUri => Uri.parse('ws://127.0.0.1:$port/ws');

  static Future<TestServer> start({
    ServerConfig config = netTestConfig,
    RoomStore? store,
    NetLimits limits = const NetLimits(metricsInterval: Duration.zero),
    RoomPolicyFactory? policyFactory,
    Clock? clock,
    BotRunner? bots,
    int seed = 1,
    bool audit = true,
    bool printLogs = false,
  }) async {
    final lines = <String>[];
    final auditor = PrivacyAuditor();
    late final TestServer ts;
    // The bin-equivalent boot: store from config (unless given), registry
    // with TimerPolicy (unless given), open rooms loaded, then listening.
    final app = await bootServer(
      config,
      store: store,
      policyFactory: policyFactory,
      clock: clock,
      bots: bots ?? InlineBotRunner(botFor: fastTestBot),
      ids: IdGenerator(Random(seed)),
      limits: limits,
      address: InternetAddress.loopbackIPv4,
      port: 0,
      logger: ServerLogger(sink: (l) {
        lines.add(l);
        // ignore: avoid_print
        if (printLogs) print(l);
      }),
      tap: (conn, msg, frame) {
        ts.framesTapped++;
        if (!audit) return;
        final uid = conn.uid;
        if (uid == null) return;
        final wire = (jsonDecode(frame) as Map).cast<String, Object?>();
        RoomActor? actor;
        for (final a in ts.registry.actors) {
          if (a.room.seatOf(uid) != null) actor = a;
        }
        if (actor == null) {
          auditor.checkDetached(uid, msg, wire);
        } else {
          auditor.check(actor, uid, msg, wire);
        }
      },
    );
    ts = TestServer._(app, lines, auditor);
    return ts;
  }

  Future<void> stop({bool closeStore = true}) =>
      app.shutdown(closeStore: closeStore);
}

/// Keys that must never appear in any frame (server.md §9.2).
const forbiddenWireKeys = {'hands', 'deck', 'matchSeed', 'faceDown', 'token'};

bool _hasForbiddenKey(Object? v) {
  if (v is Map) {
    for (final e in v.entries) {
      if (forbiddenWireKeys.contains(e.key)) return true;
      if (_hasForbiddenKey(e.value)) return true;
    }
  } else if (v is List) {
    return v.any(_hasForbiddenKey);
  }
  return false;
}

/// A WebSocket client that records every server message.
class WsClient {
  WsClient._(this.channel) {
    channel.stream.listen((data) {
      if (data is! String) {
        badFrames.add('binary');
        return;
      }
      final Map<String, Object?> j;
      try {
        j = (jsonDecode(data) as Map).cast<String, Object?>();
      } catch (e) {
        badFrames.add('unparseable: $data');
        return;
      }
      if (_hasForbiddenKey(j)) badFrames.add('forbidden key in $data');
      wire.add(j);
      final ServerMsg? m;
      try {
        m = ServerMsg.fromJson(j);
      } catch (e) {
        badFrames.add('ServerMsg.fromJson failed: $e on $data');
        return;
      }
      if (m == null) {
        badFrames.add('unknown t: $data');
        return;
      }
      messages.add(m);
      onMessage?.call(m);
      _notify();
    }, onDone: () {
      closeCode = channel.closeCode;
      closeReason = channel.closeReason;
      if (!_done.isCompleted) _done.complete();
      _notify();
    }, onError: (Object e) {
      if (!_done.isCompleted) _done.complete();
      _notify();
    });
  }

  static Future<WsClient> connect(Uri uri,
      {Map<String, Object>? headers}) async {
    final ch = IOWebSocketChannel.connect(uri, headers: headers);
    await ch.ready;
    return WsClient._(ch);
  }

  final IOWebSocketChannel channel;
  final List<ServerMsg> messages = [];
  final List<Map<String, Object?>> wire = [];
  final List<String> badFrames = [];
  void Function(ServerMsg m)? onMessage;
  int? closeCode;
  String? closeReason;
  final Completer<void> _done = Completer<void>();
  Completer<void>? _signal;
  int _cursor = 0;

  Future<void> get done => _done.future;
  bool get isDone => _done.isCompleted;

  void _notify() {
    final s = _signal;
    _signal = null;
    s?.complete();
  }

  void send(ClientMsg m) => sendRaw(jsonEncode(m.toJson()));

  void sendRaw(Object data) {
    if (isDone) return;
    try {
      channel.sink.add(data);
    } catch (_) {}
  }

  Future<void> hello(String uid,
      {String? name, String? roomId, String appVersion = '1.0.0'}) async {
    send(Hello(
        rid: 'h',
        protocol: 1,
        token: 'dev:$uid',
        appVersion: appVersion,
        name: name ?? 'P $uid',
        roomId: roomId));
  }

  /// Waits for the next message of type [T] (after the cursor) matching
  /// [where]; moves the cursor past it.
  Future<T> next<T extends ServerMsg>(
      {bool Function(T m)? where,
      Duration timeout = const Duration(seconds: 5)}) async {
    final deadline = DateTime.now().add(timeout);
    while (true) {
      while (_cursor < messages.length) {
        final m = messages[_cursor++];
        if (m is T && (where == null || where(m))) return m;
      }
      if (isDone) {
        throw StateError('socket closed ($closeCode) while waiting for $T');
      }
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) {
        throw TimeoutException('no $T within $timeout; got '
            '${messages.map((m) => m.t).toList()}');
      }
      final s = _signal ??= Completer<void>();
      await s.future.timeout(left, onTimeout: () {});
    }
  }

  /// Waits until the socket is closed; returns the close code.
  Future<int?> closed({Duration timeout = const Duration(seconds: 5)}) async {
    await done.timeout(timeout);
    return closeCode;
  }

  T? last<T extends ServerMsg>() {
    for (final m in messages.reversed) {
      if (m is T) return m;
    }
    return null;
  }

  Future<void> close() async {
    try {
      await channel.sink.close(1000);
    } catch (_) {}
  }
}

/// A TCP proxy in front of the server that can sever its connections.
class TcpProxy {
  TcpProxy._(this._server, this.targetPort) {
    _server.listen((client) async {
      try {
        final upstream =
            await Socket.connect(InternetAddress.loopbackIPv4, targetPort);
        final pair = [client, upstream];
        _pairs.add(pair);
        void kill() {
          _pairs.remove(pair);
          client.destroy();
          upstream.destroy();
        }

        client.listen(upstream.add,
            onDone: kill, onError: (Object _) => kill(), cancelOnError: true);
        upstream.listen(client.add,
            onDone: kill, onError: (Object _) => kill(), cancelOnError: true);
      } catch (_) {
        client.destroy();
      }
    });
  }

  static Future<TcpProxy> start(int targetPort) async => TcpProxy._(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0), targetPort);

  final ServerSocket _server;
  int targetPort;
  final List<List<Socket>> _pairs = [];
  int severed = 0;

  int get port => _server.port;
  Uri get wsUri => Uri.parse('ws://127.0.0.1:$port/ws');

  /// Drops every live connection abruptly (no close frames).
  void severAll() {
    for (final p in _pairs.toList()) {
      severed++;
      for (final s in p) {
        s.destroy();
      }
    }
    _pairs.clear();
  }

  Future<void> close() async {
    severAll();
    await _server.close();
  }
}

/// A headless player over real sockets. It plays a seeded random legal
/// move on its turn, re-sends the same action with [resendProbability],
/// acks hand ends, and after a drop reconnects with `hello{roomId}` and
/// re-sends its pending action.
class WsPlayer {
  WsPlayer({
    required this.uid,
    required this.rng,
    required this.uriFor,
    this.resendProbability = 0,
    this.dropAfterSend,
    this.autoReconnect = true,
  });

  final String uid;
  final Random rng;

  /// Where to connect (changes when the test switches servers / proxies).
  Uri Function() uriFor;
  final double resendProbability;

  /// Called right after an action frame is written (to sever on purpose).
  void Function(WsPlayer p)? dropAfterSend;
  bool autoReconnect;
  bool playing = true;

  WsClient? client;
  final List<WsClient> history = [];
  String? roomId;
  int connects = 0;
  int _actionNo = 0;
  int _lastActedVersion = -1;
  ActionMsg? pending;
  ActionMsg? lastAccepted;
  StateMsg? lastState;
  RoomMsg? lastRoom;
  final Set<String> sentActionIds = {};
  final Set<String> acceptedIds = {};
  int duplicates = 0, accepted = 0, rejected = 0;
  int versionRegressions = 0;
  int restartNotices = 0;
  int resentPending = 0;
  final List<String> errors = [];
  final Set<int> _acked = {};
  bool _reconnecting = false;
  bool stopped = false;
  final StreamController<void> _changes = StreamController.broadcast();

  Stream<void> get changes => _changes.stream;

  Future<void> connect() async {
    final c = await WsClient.connect(uriFor());
    connects++;
    client = c;
    history.add(c);
    c.onMessage = (m) => _onMessage(c, m);
    c.done.then((_) => _onDrop(c));
    c.hello(uid, name: 'P${uid.hashCode % 1000}', roomId: roomId);
    final p = pending;
    if (p != null && roomId != null) {
      // Resend the action whose result we never saw (same actionId).
      resentPending++;
      c.send(p);
    }
  }

  void send(ClientMsg m) => client?.send(m);

  void _onDrop(WsClient c) {
    if (stopped || !autoReconnect || !identical(c, client)) return;
    if (_reconnecting) return;
    _reconnecting = true;
    Future<void>(() async {
      for (var attempt = 0; attempt < 200 && !stopped; attempt++) {
        await Future<void>.delayed(
            Duration(milliseconds: 10 + rng.nextInt(20)));
        try {
          await connect();
          break;
        } catch (_) {
          // server not up yet (restart test): keep trying
        }
      }
      _reconnecting = false;
    });
  }

  void _onMessage(WsClient c, ServerMsg m) {
    if (!identical(c, client)) return;
    switch (m) {
      case Welcome():
        if (m.roomId != null) roomId = m.roomId;
      case RoomMsg():
        lastRoom = m;
        roomId = m.info.roomId;
      case StateMsg():
        final prev = lastState;
        // A new match restarts at 0; any other drop is a regression.
        if (prev != null &&
            m.stateVersion < prev.stateVersion &&
            m.stateVersion != 0) {
          versionRegressions++;
        }
        if (prev != null && m.stateVersion < prev.stateVersion) {
          _lastActedVersion = -1;
          _acked.clear();
        }
        lastState = m;
        for (final e in m.events) {
          if (e.kind == EventKind.handEnded) {
            final n = e.fields['handNumber'] as int;
            if (_acked.add(n)) c.send(HandAck(handNumber: n));
          }
        }
        _maybeAct(c, m);
      case ActionResult():
        if (pending?.actionId == m.actionId) pending = null;
        if (m.duplicate) {
          duplicates++;
        } else if (m.accepted) {
          accepted++;
          acceptedIds.add(m.actionId);
        } else {
          rejected++;
        }
      case ErrorMsg():
        errors.add(m.code.wire);
        final p = pending;
        if (m.code == ErrorCode.rateLimited && p != null && m.re == p.rid) {
          // Like the app: retry the same action after retryAfterMs.
          Future<void>.delayed(Duration(milliseconds: m.retryAfterMs ?? 100),
              () {
            if (identical(pending, p) && identical(client, c)) c.send(p);
          });
        }
      case ServerRestarting():
        restartNotices++;
      default:
        break;
    }
    _changes.add(null);
  }

  void _maybeAct(WsClient c, StateMsg s) {
    if (!playing || s.legal.isEmpty) return;
    if (s.stateVersion <= _lastActedVersion) return;
    if (pending != null && pending!.expectedVersion == s.stateVersion) return;
    _lastActedVersion = s.stateVersion;
    final move = s.legal[rng.nextInt(s.legal.length)];
    final id = '$uid-${(_actionNo++).toString().padLeft(6, '0')}'
        .replaceAll(RegExp(r'[^A-Za-z0-9-]'), '-');
    final msg = ActionMsg(
        rid: 'a$_actionNo',
        actionId: id,
        expectedVersion: s.stateVersion,
        move: move);
    pending = msg;
    lastAccepted = msg;
    sentActionIds.add(id);
    c.send(msg);
    if (rng.nextDouble() < resendProbability) c.send(msg);
    dropAfterSend?.call(this);
  }

  /// Re-evaluates the last `state` (after [playing] was switched back on).
  void poke() {
    final c = client, s = lastState;
    if (c != null && s != null && !c.isDone) _maybeAct(c, s);
  }

  /// Waits until [cond] holds (re-checked on every message).
  Future<void> until(bool Function() cond,
      {Duration timeout = const Duration(seconds: 60)}) async {
    final deadline = DateTime.now().add(timeout);
    while (!cond()) {
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) {
        throw TimeoutException('$uid: condition not met in $timeout');
      }
      await changes.first.timeout(
          left < const Duration(milliseconds: 200)
              ? left
              : const Duration(milliseconds: 200),
          onTimeout: () {});
    }
  }

  Future<void> stop() async {
    stopped = true;
    await client?.close();
  }
}

/// Waits until every condition holds, polling.
Future<void> eventually(bool Function() cond,
    {Duration timeout = const Duration(seconds: 30),
    String reason = ''}) async {
  final deadline = DateTime.now().add(timeout);
  while (!cond()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('not met in $timeout: $reason');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// A raw WebSocket client that writes hand-made frames (for protocol-error
/// tests web_socket_channel cannot produce).
class RawWs {
  RawWs._(this.socket) {
    socket.listen((d) {
      _buf.add(d);
      _parse();
    }, onDone: () {
      if (!_done.isCompleted) _done.complete();
    }, onError: (Object _) {
      if (!_done.isCompleted) _done.complete();
    });
  }

  final Socket socket;
  final BytesBuilder _buf = BytesBuilder();
  final List<String> texts = [];
  int? closeCode;
  bool _handshakeDone = false;
  final Completer<void> _done = Completer<void>();
  final Completer<void> _hs = Completer<void>();
  final Random _rng = Random(7);

  static Future<RawWs> connect(int port) async {
    final s = await Socket.connect(InternetAddress.loopbackIPv4, port);
    final r = RawWs._(s);
    final key = base64.encode(List.generate(16, (i) => i * 7 + 1));
    s.write('GET /ws HTTP/1.1\r\n'
        'Host: 127.0.0.1:$port\r\n'
        'Upgrade: websocket\r\n'
        'Connection: Upgrade\r\n'
        'Sec-WebSocket-Key: $key\r\n'
        'Sec-WebSocket-Version: 13\r\n\r\n');
    await r._hs.future.timeout(const Duration(seconds: 5));
    return r;
  }

  Future<void> get done => _done.future;

  void _parse() {
    var b = _buf.toBytes();
    if (!_handshakeDone) {
      final s = latin1.decode(b, allowInvalid: true);
      final i = s.indexOf('\r\n\r\n');
      if (i < 0) return;
      if (!s.startsWith('HTTP/1.1 101')) {
        throw StateError('bad handshake: $s');
      }
      _handshakeDone = true;
      _hs.complete();
      b = b.sublist(i + 4);
      _buf.clear();
      _buf.add(b);
    }
    var pos = 0;
    while (b.length - pos >= 2) {
      final op = b[pos] & 0x0F;
      var len = b[pos + 1] & 0x7F;
      var h = 2;
      if (len == 126) {
        if (b.length - pos < 4) break;
        len = (b[pos + 2] << 8) | b[pos + 3];
        h = 4;
      }
      if (b.length - pos < h + len) break;
      final p = b.sublist(pos + h, pos + h + len);
      if (op == 1) texts.add(utf8.decode(p));
      if (op == 8 && p.length >= 2) closeCode = (p[0] << 8) | p[1];
      pos += h + len;
    }
    _buf.clear();
    _buf.add(b.sublist(pos));
  }

  /// Writes one frame (masked unless [masked] is false).
  void frame(int opcode, List<int> payload,
      {bool fin = true, bool masked = true, int rsv = 0}) {
    final out = BytesBuilder()..addByte((fin ? 0x80 : 0) | rsv | opcode);
    final n = payload.length;
    final m = masked ? 0x80 : 0;
    if (n < 126) {
      out.addByte(m | n);
    } else if (n < 65536) {
      out
        ..addByte(m | 126)
        ..addByte(n >> 8)
        ..addByte(n & 0xFF);
    } else {
      out.addByte(m | 127);
      out.add((ByteData(8)..setUint64(0, n)).buffer.asUint8List());
    }
    if (masked) {
      final key = List.generate(4, (_) => _rng.nextInt(256));
      out.add(key);
      out.add([for (var i = 0; i < n; i++) payload[i] ^ key[i & 3]]);
    } else {
      out.add(payload);
    }
    socket.add(out.toBytes());
  }

  void text(String s, {bool fin = true, int opcode = 1}) =>
      frame(opcode, utf8.encode(s), fin: fin);

  Future<void> close() async => socket.destroy();
}
