/// Rate limits of server.md §8.2: token buckets, keyed limiters and the
/// failed-join lockout. Applied by the WebSocket handler **before** a frame
/// reaches the `ClientSession`. Every limiter takes its time from a [Clock]
/// so tests can use `FakeClock`.
library;

import 'dart:math';

import '../clock/clock.dart';

/// Transport limits (server.md §8.2) that are not in `ServerConfig`.
/// Defaults are the production values; tests pass their own.
class NetLimits {
  const NetLimits({
    this.messagesPerSecond = 10,
    this.messageBurst = 30,
    this.actionsPerSecond = 4,
    this.actionBurst = 8,
    this.breachesBeforeClose = 3,
    this.breachWindow = const Duration(minutes: 1),
    this.joinsPerUidPerMinute = 10,
    this.joinsPerIpPerMinute = 30,
    this.failedJoinsBeforeLockout = 5,
    this.lockoutBase = const Duration(seconds: 60),
    this.lockoutMax = const Duration(hours: 1),
    this.newSocketsPerIpPerMinute = 20,
    this.maxConnections = 1000,
    this.maxSocketsPerUid = 3,
    this.closeHandshakeTimeout = const Duration(seconds: 3),
    this.shutdownActorBudget = const Duration(seconds: 3),
    this.metricsInterval = const Duration(seconds: 60),
    this.limitLoopbackInDev = false,
  });

  /// All inbound messages, per connection.
  final double messagesPerSecond;
  final int messageBurst;

  /// `action` messages, per connection.
  final double actionsPerSecond;
  final int actionBurst;

  /// `rate_limited` answers on the all-messages bucket within
  /// [breachWindow] before the socket is closed with 4008.
  final int breachesBeforeClose;
  final Duration breachWindow;

  final int joinsPerUidPerMinute;
  final int joinsPerIpPerMinute;

  /// Failed joins (bad code) in a row per uid or IP before a lockout of
  /// [lockoutBase], doubling each time up to [lockoutMax].
  final int failedJoinsBeforeLockout;
  final Duration lockoutBase;
  final Duration lockoutMax;

  /// New sockets per IP per minute (close 4008 beyond).
  final int newSocketsPerIpPerMinute;

  /// Open sockets per process (`server_full` beyond).
  final int maxConnections;

  /// Open authenticated sockets per uid; the oldest is closed (4002).
  final int maxSocketsPerUid;

  /// How long to wait for the peer's close frame before dropping TCP.
  final Duration closeHandshakeTimeout;

  /// SIGTERM: how long each room may take to finish its current command.
  final Duration shutdownActorBudget;

  /// Period of the `metrics` log line (sockets/rooms open).
  final Duration metricsInterval;

  /// With `AUTH_MODE=dev`, loopback peers (127.0.0.1, ::1) skip the per-IP
  /// limits (new sockets, joins, failed-join lockout per IP) unless this is
  /// true: an emulator (10.0.2.2), local test friends and the dev machine
  /// all arrive as 127.0.0.1 and would share one budget. Per-uid and
  /// per-connection limits still apply. Production (`firebase`) is never
  /// exempt. Env: `LIMIT_LOOPBACK=1`.
  final bool limitLoopbackInDev;
}

/// A classic token bucket: [capacity] tokens, refilled at [perSecond].
class TokenBucket {
  TokenBucket(
      {required this.capacity, required this.perSecond, required this.clock})
      : _tokens = capacity.toDouble(),
        _lastMs = clock.nowMs();

  final int capacity;
  final double perSecond;
  final Clock clock;
  double _tokens;
  int _lastMs;

  void _refill() {
    final now = clock.nowMs();
    final dt = now - _lastMs;
    if (dt > 0) {
      _tokens = min(capacity.toDouble(), _tokens + dt * perSecond / 1000);
      _lastMs = now;
    }
  }

  /// True when the bucket is full (a keyed limiter may forget it).
  bool get isFull {
    _refill();
    return _tokens >= capacity;
  }

  /// Takes one token; returns null if allowed, else the ms until one token
  /// is available (at least 1).
  int? take() {
    _refill();
    if (_tokens >= 1) {
      _tokens -= 1;
      return null;
    }
    return max(1, ((1 - _tokens) * 1000 / perSecond).ceil());
  }
}

/// [limit] events per [window] per key (token bucket per key, refilled
/// continuously). Full buckets are forgotten so the map stays small.
class KeyedLimiter {
  KeyedLimiter(
      {required this.limit, required this.window, required this.clock});

  final int limit;
  final Duration window;
  final Clock clock;
  final Map<String, TokenBucket> _buckets = {};
  int _ops = 0;

  int get trackedKeys => _buckets.length;

  /// Null if allowed, else the ms to wait.
  int? hit(String key) {
    if (++_ops % 256 == 0) _prune();
    final b = _buckets[key] ??= TokenBucket(
        capacity: limit,
        perSecond: limit * 1000 / window.inMilliseconds,
        clock: clock);
    return b.take();
  }

  void _prune() => _buckets.removeWhere((_, b) => b.isFull);
}

/// Counts events in a sliding window (used for rate-limit breaches).
class WindowCounter {
  WindowCounter({required this.window, required this.clock});
  final Duration window;
  final Clock clock;
  final List<int> _at = [];

  /// Records one event and returns how many are inside the window.
  int add() {
    final now = clock.nowMs();
    _at.add(now);
    _at.removeWhere((t) => t <= now - window.inMilliseconds);
    return _at.length;
  }
}

class _Lock {
  int streak = 0;
  int untilMs = 0;
  int nextMs = 0;
}

/// Failed joins (bad code): after [threshold] failures in a row for a key
/// (uid or IP), the key is locked out for [base], doubling with each
/// further lockout up to [maxLockout]. A success resets the key.
class JoinLockout {
  JoinLockout({
    required this.threshold,
    required this.base,
    required this.maxLockout,
    required this.clock,
  });

  final int threshold;
  final Duration base;
  final Duration maxLockout;
  final Clock clock;
  final Map<String, _Lock> _locks = {};

  int get trackedKeys => _locks.length;

  /// Ms left on the lockout of [key], or null if it may try.
  int? retryAfter(String key) {
    final l = _locks[key];
    if (l == null) return null;
    final left = l.untilMs - clock.nowMs();
    return left > 0 ? left : null;
  }

  void failure(String key) {
    final l = _locks[key] ??= _Lock();
    l.streak++;
    if (l.streak >= threshold) {
      final dur = l.nextMs == 0 ? base.inMilliseconds : l.nextMs;
      l.untilMs = clock.nowMs() + dur;
      l.nextMs = min(dur * 2, maxLockout.inMilliseconds);
      l.streak = 0;
    }
    if (_locks.length > 10000) _prune();
  }

  void success(String key) => _locks.remove(key);

  void _prune() {
    final now = clock.nowMs();
    _locks.removeWhere(
        (_, l) => l.untilMs + maxLockout.inMilliseconds < now && l.streak == 0);
  }
}

/// The process-wide limiters (keyed by uid or IP), shared by all sockets.
class SharedLimits {
  SharedLimits(
      {required NetLimits limits,
      required int createsPerUidPerHour,
      required Clock clock})
      : creates = KeyedLimiter(
            limit: createsPerUidPerHour,
            window: const Duration(hours: 1),
            clock: clock),
        joinsByUid = KeyedLimiter(
            limit: limits.joinsPerUidPerMinute,
            window: const Duration(minutes: 1),
            clock: clock),
        joinsByIp = KeyedLimiter(
            limit: limits.joinsPerIpPerMinute,
            window: const Duration(minutes: 1),
            clock: clock),
        socketsByIp = KeyedLimiter(
            limit: limits.newSocketsPerIpPerMinute,
            window: const Duration(minutes: 1),
            clock: clock),
        failedJoins = JoinLockout(
            threshold: limits.failedJoinsBeforeLockout,
            base: limits.lockoutBase,
            maxLockout: limits.lockoutMax,
            clock: clock);

  final KeyedLimiter creates;
  final KeyedLimiter joinsByUid;
  final KeyedLimiter joinsByIp;
  final KeyedLimiter socketsByIp;

  /// Keys are `uid:<uid>` and `ip:<ip>`.
  final JoinLockout failedJoins;
}
