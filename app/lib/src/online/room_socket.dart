/// The one shared WebSocket to the game server (docs/friends/app.md §4.4).
///
/// [RoomSocket] owns connecting, `hello`, reconnecting with backoff, the
/// app-level heartbeat and close-code handling. It knows nothing about
/// rooms: it emits every parsed [ServerMessage] on [messages] and the
/// connection state on [statusChanges]. The room controller listens to both.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:web_socket_channel/web_socket_channel.dart';

import 'protocol.dart';

/// Connection state of a [RoomSocket].
enum ConnectionStatus {
  /// Not started.
  idle,

  /// First connect in progress (socket or hello).
  connecting,

  /// `welcome` received; messages can be sent.
  online,

  /// Lost the connection; retrying with backoff.
  reconnecting,

  /// Closed 4002: this uid opened the game on another device. Terminal.
  replaced,

  /// The server refused this app version. Terminal; offline play still works.
  upgradeRequired,

  /// The token was refused even after a refresh. Terminal.
  authFailed,

  /// [RoomSocket.stop] was called.
  stopped;

  /// No more automatic reconnects in this state.
  bool get isTerminal =>
      this == replaced ||
      this == upgradeRequired ||
      this == authFailed ||
      this == stopped;
}

/// Supplies the `hello` token. Dev servers accept `dev:<uid>`; Firebase
/// (M4) will return a fresh ID token, refreshed when [refresh] is true.
abstract class TokenSource {
  Future<String> token({bool refresh = false});
}

/// `dev:<uid>` tokens for a server started with `AUTH_MODE=dev`.
class DevTokenSource implements TokenSource {
  DevTokenSource(this._uid);

  /// The uid (may be loaded asynchronously, e.g. from the identity file).
  final FutureOr<String> Function() _uid;

  @override
  Future<String> token({bool refresh = false}) async => 'dev:${await _uid()}';
}

/// What a reconnect `hello` should resume: the current room and the last
/// state version seen.
class ResumeInfo {
  const ResumeInfo({this.roomId, this.lastVersion});
  final String? roomId;
  final int? lastVersion;
}

/// Exponential backoff: [initial] doubling per attempt up to [max], each
/// delay scaled by a random factor in `1 ± jitter`.
class BackoffPolicy {
  const BackoffPolicy({
    this.initial = const Duration(milliseconds: 500),
    this.max = const Duration(seconds: 15),
    this.jitter = 0.3,
  });

  final Duration initial;
  final Duration max;
  final double jitter;

  /// The base delay (no jitter) before reconnect attempt [attempt] (0-based).
  Duration base(int attempt) {
    final ms = initial.inMilliseconds * pow(2, min(attempt, 30));
    return Duration(milliseconds: min(ms, max.inMilliseconds).round());
  }

  /// The jittered delay before attempt [attempt].
  Duration delay(int attempt, Random random) {
    final factor = 1 + jitter * (random.nextDouble() * 2 - 1);
    return Duration(
      milliseconds: (base(attempt).inMilliseconds * factor).round(),
    );
  }
}

/// Opens a WebSocket channel (tests may wrap or replace it).
typedef ChannelConnector = WebSocketChannel Function(Uri url);

/// Close codes sent by the server (server README, S2).
abstract final class ServerCloseCodes {
  static const normal = 1000;
  static const helloRequired = 4000;
  static const roomMoved = 4001;
  static const replaced = 4002;
  static const idle = 4003;
  static const policy = 4008;
  static const restart = 1012;
  static const tryAgainLater = 1013;
}

/// Request id of the `hello` message: an `error` with `re == helloRid` is
/// the answer to the hello (e.g. the resumed room is gone).
const String helloRid = 'hello';

class RoomSocket {
  RoomSocket({
    required this.url,
    required this.tokens,
    required this.appVersion,
    required this.displayName,
    ResumeInfo Function()? resume,
    ChannelConnector? connector,
    this.backoff = const BackoffPolicy(),
    this.pingInterval = const Duration(seconds: 10),
    this.maxMissedPongs = 2,
    this.helloTimeout = const Duration(seconds: 10),
    this.games,
    Random? random,
    int Function()? nowMs,
  }) : _resume = resume ?? (() => const ResumeInfo()),
       _connector = connector ?? WebSocketChannel.connect,
       _random = random ?? Random(),
       _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final Uri url;
  final TokenSource tokens;
  final String appVersion;
  final BackoffPolicy backoff;
  final Duration pingInterval;
  final int maxMissedPongs;
  final Duration helloTimeout;

  /// Sent as `hello.games` when set (the app passes [supportedGames]);
  /// without it the server treats this client as 29-only.
  final List<String>? games;

  /// Name sent in each `hello` (read at connect time).
  final String Function() displayName;
  final ResumeInfo Function() _resume;
  final ChannelConnector _connector;
  final Random _random;
  final int Function() _nowMs;

  final _messages = StreamController<ServerMessage>.broadcast();
  final _status = StreamController<ConnectionStatus>.broadcast();
  final _attempts = StreamController<int>.broadcast();

  ConnectionStatus _state = ConnectionStatus.idle;
  WebSocketChannel? _channel;
  StreamSubscription<Object?>? _sub;
  int _gen = 0;
  int _attempt = 0;
  int _rid = 0;
  bool _welcomed = false;
  bool _refreshToken = false;
  bool _authRetried = false;
  Duration? _restartDelay;
  Timer? _reconnectTimer;
  Timer? _pingTimer;
  Timer? _helloTimer;
  int _outstandingPings = 0;
  bool _disposed = false;

  /// Every parsed server message, in order (unknown types are dropped).
  Stream<ServerMessage> get messages => _messages.stream;

  /// Connection state changes.
  Stream<ConnectionStatus> get statusChanges => _status.stream;
  ConnectionStatus get status => _state;

  /// Failed connects since the last `welcome` (0 while online).
  int get attempt => _attempt;

  /// [attempt] each time a reconnect is scheduled (1, 2, 3, …), and 0 when
  /// a `welcome` resets it.
  Stream<int> get attemptChanges => _attempts.stream;

  /// When the scheduled reconnect starts (local time), or null.
  DateTime? nextRetryAt;

  /// The last connect attempt could not even open a WebSocket (server down,
  /// no network, wrong address), as opposed to a socket that opened and
  /// then dropped or got no `welcome`. Cleared when a socket opens.
  bool unreachable = false;

  /// Last measured ping round trip.
  Duration? rtt;

  /// `serverNow - localNow` (ms), from the last welcome/pong.
  int clockOffsetMs = 0;

  /// From `error{upgrade_required}`.
  String? minAppVersion;

  /// Close code of the last socket that closed (null if none yet).
  int? lastCloseCode;

  /// Number of sockets opened so far (tests).
  int connectCount = 0;

  /// Test hook: sees every raw inbound text frame.
  @visibleForTesting
  void Function(String frame)? debugOnFrame;

  /// Test hook: rewrite an outbound message, or return null to drop it (as if
  /// lost on the network). `hello` is not filtered.
  @visibleForTesting
  ClientMessage? Function(ClientMessage msg)? debugOutbound;

  /// Test hook: return true to drop a parsed inbound message.
  @visibleForTesting
  bool Function(ServerMessage msg)? debugDropInbound;

  /// Server time estimate (epoch ms).
  int serverNowMs() => _nowMs() + clockOffsetMs;

  /// Starts connecting (no-op unless idle, stopped or terminal).
  void start() {
    if (_disposed) return;
    if (_state == ConnectionStatus.online ||
        _state == ConnectionStatus.connecting ||
        _state == ConnectionStatus.reconnecting) {
      return;
    }
    _attempt = 0;
    _authRetried = false;
    _refreshToken = false;
    _connect(first: true);
  }

  /// Retries at once (app resumed, network back). No-op while online or
  /// terminal.
  void reconnectNow() {
    if (_disposed || _state.isTerminal || _state == ConnectionStatus.online) {
      return;
    }
    _reconnectTimer?.cancel();
    _connect();
  }

  /// Drops the current socket and reconnects after the usual backoff, as if
  /// the network had failed (heartbeat timeout; tests).
  void dropConnection() {
    if (_disposed || _state.isTerminal) return;
    _drop(code: 4100, reason: 'client drop');
    _scheduleReconnect();
  }

  /// Sends [msg] if online. Assigns a request id when [msg] has none and
  /// returns it; returns null (nothing sent) when not online.
  String? send(ClientMessage msg) {
    final ch = _channel;
    if (_state != ConnectionStatus.online || ch == null) return null;
    final m = msg.rid == null ? msg.withRid('c${++_rid}') : msg;
    final filter = debugOutbound;
    final out = filter == null ? m : filter(m);
    if (out == null) return m.rid;
    try {
      ch.sink.add(jsonEncode(out.toJson()));
    } on Object {
      return null;
    }
    return m.rid;
  }

  /// Closes cleanly; no reconnects until [start] is called again.
  Future<void> stop() async {
    _cancelTimers();
    _drop(code: ServerCloseCodes.normal, reason: 'bye');
    _setStatus(ConnectionStatus.stopped);
  }

  Future<void> dispose() async {
    if (_disposed) return;
    await stop();
    _disposed = true;
    await _messages.close();
    await _status.close();
    await _attempts.close();
  }

  // -------------------------------------------------------------- internals

  void _setStatus(ConnectionStatus s) {
    if (_state == s) return;
    _state = s;
    if (!_status.isClosed) _status.add(s);
  }

  void _cancelTimers() {
    _reconnectTimer?.cancel();
    _pingTimer?.cancel();
    _helloTimer?.cancel();
    _reconnectTimer = _pingTimer = _helloTimer = null;
  }

  /// Forgets the current channel; its late events are ignored (generation).
  void _drop({required int code, required String reason}) {
    _gen++;
    _pingTimer?.cancel();
    _helloTimer?.cancel();
    final ch = _channel;
    final sub = _sub;
    _channel = null;
    _sub = null;
    _welcomed = false;
    if (ch != null) {
      unawaited(
        Future(() async {
          try {
            await ch.sink.close(code, reason);
          } on Object {
            // Already closed.
          }
          await sub?.cancel();
        }),
      );
    }
  }

  Future<void> _connect({bool first = false}) async {
    _drop(code: ServerCloseCodes.normal, reason: 'reconnect');
    final gen = _gen;
    _setStatus(
      first ? ConnectionStatus.connecting : ConnectionStatus.reconnecting,
    );
    final WebSocketChannel ch;
    try {
      connectCount++;
      ch = _connector(url);
      await ch.ready;
    } on Object {
      if (gen == _gen && !_state.isTerminal) {
        unreachable = true;
        _scheduleReconnect();
      }
      return;
    }
    if (gen == _gen) unreachable = false;
    if (gen != _gen || _state.isTerminal || _disposed) {
      unawaited(ch.sink.close(ServerCloseCodes.normal).catchError((_) {}));
      return;
    }
    _channel = ch;
    _sub = ch.stream.listen(
      (data) => _onData(gen, data),
      onDone: () => _onClosed(gen, ch),
      onError: (Object _) {},
      cancelOnError: false,
    );
    final String token;
    try {
      token = await tokens.token(refresh: _refreshToken);
    } on Object {
      if (gen == _gen) {
        _drop(code: ServerCloseCodes.normal, reason: 'no token');
        _scheduleReconnect();
      }
      return;
    }
    if (gen != _gen) return;
    _refreshToken = false;
    final resume = _resume();
    final hello = HelloMsg(
      rid: helloRid,
      token: token,
      appVersion: appVersion,
      name: displayName(),
      roomId: resume.roomId,
      lastVersion: resume.lastVersion,
      games: games,
    );
    try {
      ch.sink.add(jsonEncode(hello.toJson()));
    } on Object {
      // The close event follows.
    }
    _helloTimer = Timer(helloTimeout, () {
      if (gen == _gen && !_welcomed) {
        _drop(code: 4101, reason: 'no welcome');
        _scheduleReconnect();
      }
    });
  }

  void _scheduleReconnect() {
    if (_disposed || _state.isTerminal) return;
    _reconnectTimer?.cancel();
    _setStatus(ConnectionStatus.reconnecting);
    final restart = _restartDelay;
    _restartDelay = null;
    final Duration delay;
    if (restart != null) {
      // serverRestarting{retryAfterMs}: wait that long, ±jitter.
      final f = 1 + backoff.jitter * (_random.nextDouble() * 2 - 1);
      delay = Duration(milliseconds: (restart.inMilliseconds * f).round());
    } else {
      delay = backoff.delay(_attempt, _random);
    }
    _attempt++;
    nextRetryAt = DateTime.now().add(delay);
    if (!_attempts.isClosed) _attempts.add(_attempt);
    _reconnectTimer = Timer(delay, () {
      _reconnectTimer = null;
      nextRetryAt = null;
      _connect();
    });
  }

  void _onClosed(int gen, WebSocketChannel ch) {
    if (gen != _gen) return;
    lastCloseCode = ch.closeCode;
    _channel = null;
    _sub = null;
    _welcomed = false;
    _pingTimer?.cancel();
    _helloTimer?.cancel();
    if (_disposed || _state.isTerminal) return;
    if (ch.closeCode == ServerCloseCodes.replaced) {
      _cancelTimers();
      _setStatus(ConnectionStatus.replaced);
      return;
    }
    if (ch.closeCode == ServerCloseCodes.roomMoved) {
      // Another instance owns the room: retry soon, from a short delay.
      _attempt = 0;
    }
    _scheduleReconnect();
  }

  void _onData(int gen, Object? data) {
    if (gen != _gen || data is! String) return;
    debugOnFrame?.call(data);
    final ServerMessage? msg;
    try {
      final json = jsonDecode(data);
      if (json is! Map) return;
      msg = ServerMessage.fromJson(json.cast<String, Object?>());
    } on Object {
      return; // Malformed frame: ignore it.
    }
    if (msg == null) return;
    if (debugDropInbound?.call(msg) ?? false) return;
    switch (msg) {
      case WelcomeMsg():
        _welcomed = true;
        _helloTimer?.cancel();
        final hadAttempts = _attempt != 0;
        _attempt = 0;
        nextRetryAt = null;
        if (hadAttempts && !_attempts.isClosed) _attempts.add(0);
        _authRetried = false;
        clockOffsetMs = msg.serverNow - _nowMs();
        _startPings(gen);
        _setStatus(ConnectionStatus.online);
      case PongMsg():
        _outstandingPings = 0;
        final now = _nowMs();
        final rttMs = max(0, now - msg.ts);
        rtt = Duration(milliseconds: rttMs);
        clockOffsetMs = msg.serverNow + rttMs ~/ 2 - now;
      case ServerRestartingMsg():
        _restartDelay = Duration(milliseconds: msg.retryAfterMs);
      case ErrorMsg() when !_welcomed && msg.re == helloRid:
        if (_onHelloError(msg)) return;
      default:
        break;
    }
    if (!_messages.isClosed) _messages.add(msg);
  }

  /// Handles a refused `hello`. Returns true if the message was consumed.
  bool _onHelloError(ErrorMsg msg) {
    switch (msg.code) {
      case ErrorCode.upgradeRequired:
        minAppVersion = msg.minAppVersion;
        _cancelTimers();
        _drop(code: ServerCloseCodes.normal, reason: 'upgrade');
        _setStatus(ConnectionStatus.upgradeRequired);
        if (!_messages.isClosed) _messages.add(msg);
        return true;
      case ErrorCode.unauthenticated || ErrorCode.tokenExpired:
        if (_authRetried) {
          _cancelTimers();
          _drop(code: ServerCloseCodes.normal, reason: 'auth');
          _setStatus(ConnectionStatus.authFailed);
          if (!_messages.isClosed) _messages.add(msg);
        } else {
          _authRetried = true;
          _refreshToken = true;
          _drop(code: ServerCloseCodes.normal, reason: 'refresh token');
          _attempt = 0;
          _scheduleReconnect();
        }
        return true;
      default:
        return false;
    }
  }

  void _startPings(int gen) {
    _pingTimer?.cancel();
    _outstandingPings = 0;
    _pingTimer = Timer.periodic(pingInterval, (_) {
      if (gen != _gen) return;
      if (_outstandingPings >= maxMissedPongs) {
        // Half-open socket: force a reconnect.
        dropConnection();
        return;
      }
      _outstandingPings++;
      send(PingMsg(ts: _nowMs()));
    });
  }
}
