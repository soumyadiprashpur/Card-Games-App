/// The periodic room sweep (server.md §3.2 "Close", §3.6).
///
/// Every `config.sweepInterval` it applies the close rules to every room in
/// memory and purges expired rows from the store:
/// - room older than `config.roomMaxAge` (12 h) → `roomClosed{expired}`;
/// - no seated human connected for `config.roomIdleClose` (15 min), counted
///   from the first sweep that saw the room without one → `idle`;
/// - a post-match lobby with no commit for `config.postMatchIdleClose`
///   (15 min) → `idle`;
/// - then `registry.purgeExpired()` (closed rooms past their retention).
///
/// [TimerPolicy] closes idle rooms on precise timers; the sweep is the
/// backstop and the only place the age cap is applied. Closing goes through
/// [RoomControl.closeRoom] (a mailbox command), so a sweep never races the
/// room's own writer.
library;

import 'dart:async';

import '../clock/clock.dart';
import '../config.dart';
import 'registry.dart';
import 'room_actor.dart';
import 'room_model.dart';

/// What one sweep did.
class SweepResult {
  const SweepResult({
    this.expired = 0,
    this.idle = 0,
    this.postMatchIdle = 0,
    this.purged = 0,
  });
  final int expired;
  final int idle;
  final int postMatchIdle;
  final int purged;
  int get closed => expired + idle + postMatchIdle;

  @override
  String toString() => 'SweepResult(expired: $expired, idle: $idle, '
      'postMatchIdle: $postMatchIdle, purged: $purged)';
}

class Sweeper {
  Sweeper({required this.registry, LogFn? log}) : _log = log ?? _noLog;

  static void _noLog(String _) {}

  final RoomRegistry registry;
  final LogFn _log;

  Clock get clock => registry.clock;
  ServerConfig get config => registry.config;

  ClockTimer? _timer;
  bool _stopped = true;

  /// roomId → first sweep time at which no seated human was connected.
  final Map<String, int> _noHumanSince = {};

  /// The sweep in progress (or the last one), for tests.
  Future<SweepResult>? lastSweep;

  bool get isRunning => !_stopped;

  /// Sweeps every `config.sweepInterval` until [stop].
  void start() {
    if (!_stopped) return;
    _stopped = false;
    _schedule();
  }

  void stop() {
    _stopped = true;
    _timer?.cancel();
    _timer = null;
  }

  void _schedule() {
    if (_stopped) return;
    _timer = clock.timer(config.sweepInterval, () {
      _timer = null;
      final f = sweep();
      lastSweep = f;
      f.then((_) => _schedule(), onError: (Object e, StackTrace st) {
        _log('sweep failed: $e\n$st');
        _schedule();
      });
    });
  }

  /// One sweep. Closes rooms (awaiting each close) and purges the store.
  Future<SweepResult> sweep() async {
    final now = clock.nowMs();
    var expired = 0, idle = 0, postMatch = 0;
    final live = <String>{};
    final closes = <Future<void>>[];
    for (final RoomActor a in registry.actors.toList()) {
      if (a.isGone) continue;
      final r = a.room;
      if (r.status == RoomStatus.closed) continue;
      live.add(r.roomId);
      String? reason;
      if (now - r.createdAtMs >= config.roomMaxAge.inMilliseconds) {
        reason = 'expired';
        expired++;
      } else if (!a.anyHumanConnected) {
        final since = _noHumanSince.putIfAbsent(r.roomId, () => now);
        if (now - since >= config.roomIdleClose.inMilliseconds) {
          reason = 'idle';
          idle++;
        }
      } else {
        _noHumanSince.remove(r.roomId);
        if (r.status == RoomStatus.lobby &&
            r.matchNo > 0 &&
            now - r.updatedAtMs >= config.postMatchIdleClose.inMilliseconds) {
          reason = 'idle';
          postMatch++;
        }
      }
      if (reason != null) {
        _log('sweep: closing room ${r.roomId} ($reason)');
        closes.add(a.closeRoom(reason));
      }
    }
    _noHumanSince.removeWhere((id, _) => !live.contains(id));
    await Future.wait(closes);
    var purged = 0;
    try {
      purged = await registry.purgeExpired();
    } catch (e) {
      _log('sweep: purge failed: $e');
    }
    return SweepResult(
        expired: expired, idle: idle, postMatchIdle: postMatch, purged: purged);
  }
}
