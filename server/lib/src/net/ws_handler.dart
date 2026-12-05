/// Per-socket handling (server.md §4.1, §8.2): one [ClientSession] per
/// WebSocket, frame limits, the hello deadline, ping and idle timeouts,
/// rate limits before a frame reaches the session, the per-uid socket cap,
/// and the drain used by graceful shutdown. Also the structured JSON logger.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../auth/authenticator.dart';
import '../clock/clock.dart';
import '../config.dart';
import '../protocol/client_messages.dart';
import '../protocol/codec.dart';
import '../protocol/errors.dart';
import '../protocol/server_messages.dart';
import '../protocol/validation.dart';
import '../room/registry.dart';
import '../session/client_session.dart';
import 'rate_limit.dart';
import 'socket_connection.dart';

/// One JSON object per line on stdout (server.md §10.1). Never log tokens,
/// hands, seeds or full state; uids only through [hashUid].
class ServerLogger {
  ServerLogger({void Function(String line)? sink, this.debug = false})
      : _sink = sink ?? stdout.writeln;

  final void Function(String line) _sink;
  final bool debug;

  static String hashUid(String? uid) => uid == null
      ? '-'
      : sha256.convert(utf8.encode(uid)).toString().substring(0, 12);

  void log(String severity, String msg,
      [Map<String, Object?> fields = const {}]) {
    if (severity == 'DEBUG' && !debug) return;
    try {
      _sink(jsonEncode({
        'severity': severity,
        'msg': msg,
        'time': DateTime.now().toUtc().toIso8601String(),
        ...fields,
      }));
    } catch (_) {
      // Logging must never break the server.
    }
  }

  void info(String msg, [Map<String, Object?> f = const {}]) =>
      log('INFO', msg, f);
  void warn(String msg, [Map<String, Object?> f = const {}]) =>
      log('WARNING', msg, f);
  void error(String msg, [Map<String, Object?> f = const {}]) =>
      log('ERROR', msg, f);
}

/// Test/diagnostic hook: every message written to any socket, with its
/// exact frame text.
typedef SendTap = void Function(
    SocketConnection conn, ServerMsg msg, String frame);

/// Accepts WebSocket upgrades and tracks every open connection.
class WsEndpoint {
  WsEndpoint({
    required this.registry,
    required this.auth,
    required this.config,
    required this.clock,
    required this.limits,
    required this.logger,
    this.tap,
  }) : shared = SharedLimits(
            limits: limits,
            createsPerUidPerHour: config.createsPerUidPerHour,
            clock: clock);

  final RoomRegistry registry;
  final Authenticator auth;
  final ServerConfig config;
  final Clock clock;
  final NetLimits limits;
  final ServerLogger logger;
  final SharedLimits shared;
  SendTap? tap;

  final Set<ConnectionHandler> _open = {};
  final Map<String, List<ConnectionHandler>> _byUid = {};
  bool _draining = false;

  int get openCount => _open.length;
  bool get draining => _draining;
  Iterable<ConnectionHandler> get connections => _open;

  /// Handles a request for `/ws` from [ip].
  Future<void> handleUpgrade(HttpRequest req, String ip) async {
    final bad = checkUpgradeRequest(req);
    if (bad != null) {
      req.response.statusCode =
          bad == 'version' ? HttpStatus.upgradeRequired : HttpStatus.badRequest;
      if (bad == 'version') {
        req.response.headers.set('Sec-WebSocket-Version', '13');
      }
      await req.response.close();
      return;
    }
    if (_draining) {
      req.response.statusCode = HttpStatus.serviceUnavailable;
      await req.response.close();
      return;
    }
    final Socket socket;
    try {
      socket = await acceptUpgrade(req);
    } catch (e) {
      logger.warn('upgrade_failed', {'error': '$e'});
      return;
    }
    late final ConnectionHandler h;
    final ws = WsSocket(
      socket,
      maxMessageBytes: config.maxFrameBytes,
      closeTimeout: limits.closeHandshakeTimeout,
      onText: (t) => h.onText(t),
      onBinary: () => h.onBinary(),
    );
    final conn = SocketConnection(ws, remoteIp: ip);
    h = ConnectionHandler._(this, conn, ip);
    _open.add(h);
    h._start();

    if (_open.length > limits.maxConnections) {
      logger.warn('server_full', {'open': _open.length});
      conn.send(ErrorMsg(
          code: ErrorCode.serverFull, message: 'Server is full; try later.'));
      conn.close(WsClose.tryAgainLater, 'server_full');
      return;
    }
    final wait = ipLimited(ip) ? shared.socketsByIp.hit(ip) : null;
    if (wait != null) {
      logger.warn('rate_limited', {'what': 'socket', 'ip': ip});
      conn.send(ErrorMsg(
          code: ErrorCode.rateLimited,
          message: 'Too many connections.',
          retryAfterMs: wait));
      conn.close(CloseCodes.policy, 'rate_limited');
    }
  }

  void _authed(ConnectionHandler h, String uid) {
    final list = _byUid.putIfAbsent(uid, () => []);
    list.add(h);
    while (list.length > limits.maxSocketsPerUid) {
      final oldest = list.removeAt(0);
      oldest.conn.close(CloseCodes.replaced, 'too_many_sockets');
    }
  }

  void _gone(ConnectionHandler h) {
    _open.remove(h);
    final uid = h.conn.uid;
    if (uid != null) {
      final list = _byUid[uid];
      list?.remove(h);
      if (list != null && list.isEmpty) _byUid.remove(uid);
    }
  }

  /// Graceful shutdown, transport part (server.md §10.3): stop reading
  /// frames, send `serverRestarting`, close with 1012, wait for the sockets
  /// to finish (bounded), then drop the rest.
  Future<void> drain({int retryAfterMs = 1000}) async {
    _draining = true;
    final all = _open.toList();
    for (final h in all) {
      h.conn.send(ServerRestarting(retryAfterMs: retryAfterMs));
      h.conn.close(CloseCodes.restart, 'restart');
    }
    await Future.wait([for (final h in all) h.finished])
        .timeout(limits.closeHandshakeTimeout + const Duration(seconds: 1),
            onTimeout: () {
      for (final h in all) {
        h.conn.ws.destroy();
      }
      return const [];
    });
  }

  void markDraining() => _draining = true;

  /// Whether the per-IP limits apply to [ip] (see
  /// [NetLimits.limitLoopbackInDev]).
  bool ipLimited(String ip) {
    if (limits.limitLoopbackInDev || config.authMode != AuthMode.dev) {
      return true;
    }
    return !(InternetAddress.tryParse(ip)?.isLoopback ?? false);
  }
}

/// One socket: owns its [ClientSession], timers and per-connection limits.
class ConnectionHandler {
  ConnectionHandler._(this.endpoint, this.conn, this.ip)
      : _all = TokenBucket(
            capacity: endpoint.limits.messageBurst,
            perSecond: endpoint.limits.messagesPerSecond,
            clock: endpoint.clock),
        _actions = TokenBucket(
            capacity: endpoint.limits.actionBurst,
            perSecond: endpoint.limits.actionsPerSecond,
            clock: endpoint.clock),
        _breaches = WindowCounter(
            window: endpoint.limits.breachWindow, clock: endpoint.clock) {
    session = ClientSession(
      outbox: conn,
      auth: endpoint.auth,
      registry: endpoint.registry,
      config: endpoint.config,
      clock: endpoint.clock,
    );
    conn.onSend = (c, msg, frame) {
      c.uid ??= session.user?.uid;
      endpoint.tap?.call(c, msg, frame);
    };
  }

  final WsEndpoint endpoint;
  final SocketConnection conn;
  final String ip;
  late final ClientSession session;

  final TokenBucket _all;
  final TokenBucket _actions;
  final WindowCounter _breaches;

  ClockTimer? _helloTimer;
  ClockTimer? _pingTimer;
  ClockTimer? _idleTimer;
  Future<void> _tail = Future<void>.value();
  bool _authed = false;
  bool _ended = false;
  final Completer<void> _finished = Completer<void>();

  // Join outcome tracking (failed-join lockout).
  JoinRoom? _joining;
  bool _joinFailed = false;
  bool _joinOk = false;

  /// Completes after the socket is gone and the session was told.
  Future<void> get finished => _finished.future;

  ServerLogger get _log => endpoint.logger;
  ServerConfig get _cfg => endpoint.config;
  Clock get _clock => endpoint.clock;

  void _start() {
    _log.info('connect', {'conn': conn.id, 'ip': ip});
    _helloTimer = _clock.timer(_cfg.helloDeadline, () {
      if (_authed || _ended) return;
      conn.send(ErrorMsg(
          code: ErrorCode.unauthenticated, message: 'hello not received.'));
      conn.close(CloseCodes.helloRequired, 'hello timeout');
    });
    _armPing();
    final prevTap = conn.onSend;
    conn.onSend = (c, msg, frame) {
      prevTap?.call(c, msg, frame);
      final j = _joining;
      if (j != null) {
        if (msg is ErrorMsg &&
            msg.code == ErrorCode.roomNotFound &&
            msg.re == j.rid) {
          _joinFailed = true;
        } else if (msg is RoomMsg) {
          _joinOk = true;
        }
      }
    };
    conn.ws.done.then((_) => _onClosed());
  }

  void _armPing() {
    _pingTimer?.cancel();
    _pingTimer = _clock.timer(_cfg.pingTimeout, () {
      if (_ended) return;
      _log.info('ping_timeout', {'conn': conn.id});
      conn.close(CloseCodes.idle, 'ping timeout');
    });
  }

  void _armIdle() {
    _idleTimer?.cancel();
    _idleTimer = _clock.timer(_cfg.idleSocketClose, () async {
      if (_ended) return;
      final uid = session.user?.uid;
      final inRoom =
          uid != null && await endpoint.registry.roomIdForUid(uid) != null;
      if (_ended) return;
      if (inRoom) {
        _armIdle();
      } else {
        _log.info('idle_close', {'conn': conn.id});
        conn.close(CloseCodes.idle, 'idle');
      }
    });
  }

  void onBinary() {
    _log.info('binary_frame', {'conn': conn.id});
  }

  void onText(String text) {
    if (_ended || conn.isClosed || endpoint.draining) return;
    _armPing();
    // (The codec already refused frames over maxFrameBytes with 1009; this
    // also covers multi-byte characters counted by the decoder.)
    final wait = _all.take();
    if (wait != null) {
      final n = _breaches.add();
      _log.warn(
          'rate_limited', {'what': 'messages', 'conn': conn.id, 'breaches': n});
      conn.send(ErrorMsg(
          re: ridOf(text),
          code: ErrorCode.rateLimited,
          message: 'Too many messages.',
          retryAfterMs: wait));
      if (n >= endpoint.limits.breachesBeforeClose) {
        conn.close(CloseCodes.policy, 'rate_limited');
      }
      return;
    }
    final ClientMsg msg;
    try {
      msg = decodeClientFrame(text,
          maxBytes: _cfg.maxFrameBytes,
          maxDepth: _cfg.maxJsonDepth,
          maxSeat: maxSeatIndex);
    } on ProtocolException {
      _log.info('bad_frame', {'conn': conn.id, 'authed': _authed});
      // The session sends the error (and closes 4000 before hello).
      _chain(() => session.handleFrame(text));
      return;
    }
    final limited = _perTypeLimit(msg);
    if (limited != null) {
      _log.warn('rate_limited', {'what': msg.t, 'conn': conn.id});
      conn.send(ErrorMsg(
          re: msg.rid,
          code: ErrorCode.rateLimited,
          message: 'Too many requests; slow down.',
          retryAfterMs: limited));
      return;
    }
    _chain(() => _process(msg));
  }

  int? _perTypeLimit(ClientMsg msg) {
    final s = endpoint.shared;
    final uid = session.user?.uid;
    switch (msg) {
      case ActionMsg() || PokerActionMsg():
        return _actions.take();
      case CreateRoom() when uid != null:
        return s.creates.hit(uid);
      case JoinRoom() when uid != null:
        final a = s.failedJoins.retryAfter('uid:$uid');
        final perIp = endpoint.ipLimited(ip);
        final b = perIp ? s.failedJoins.retryAfter('ip:$ip') : null;
        if (a != null || b != null) {
          return a == null ? b : (b == null ? a : (a > b ? a : b));
        }
        return s.joinsByUid.hit(uid) ?? (perIp ? s.joinsByIp.hit(ip) : null);
      default:
        return null;
    }
  }

  void _chain(Future<void> Function() work) {
    _tail = _tail.then((_) async {
      try {
        await work();
      } catch (e, st) {
        _log.error('handler_error', {'conn': conn.id, 'error': '$e\n$st'});
      }
    });
  }

  Future<void> _process(ClientMsg msg) async {
    if (msg is JoinRoom) {
      _joining = msg;
      _joinFailed = false;
      _joinOk = false;
    }
    try {
      await session.handle(msg);
    } finally {
      if (msg is JoinRoom) {
        _joining = null;
        final uid = session.user?.uid;
        final s = endpoint.shared;
        if (uid != null && _joinFailed) {
          s.failedJoins.failure('uid:$uid');
          if (endpoint.ipLimited(ip)) s.failedJoins.failure('ip:$ip');
          _log.info('join_failed', {'conn': conn.id});
        } else if (uid != null && _joinOk) {
          s.failedJoins.success('uid:$uid');
          s.failedJoins.success('ip:$ip');
        }
      }
    }
    final user = session.user;
    if (!_authed && user != null && !_ended) {
      _authed = true;
      _helloTimer?.cancel();
      conn.uid = user.uid;
      endpoint._authed(this, user.uid);
      _log.info('hello', {
        'conn': conn.id,
        'uid': ServerLogger.hashUid(user.uid),
        'provider': user.provider,
      });
      _armIdle();
    } else if (_authed && msg is! Ping) {
      _armIdle();
    }
  }

  void _onClosed() {
    if (_ended) return;
    _ended = true;
    _helloTimer?.cancel();
    _pingTimer?.cancel();
    _idleTimer?.cancel();
    endpoint._gone(this);
    _log.info('disconnect', {
      'conn': conn.id,
      'uid': ServerLogger.hashUid(conn.uid),
      'code': conn.ws.sentCloseCode ?? conn.ws.peerCloseCode,
    });
    // Frames already received are still processed (an action that arrived
    // before the drop counts), then the seat becomes disconnected.
    _chain(() => session.connectionClosed());
    _tail.whenComplete(() {
      if (!_finished.isCompleted) _finished.complete();
    });
  }
}
