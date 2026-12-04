import 'clock.dart';

/// Manually advanced clock for tests. Timers fire only from [advance],
/// [advanceToNextTimer] or [fireDue], in due-time order (ties in creation
/// order).
class FakeClock implements Clock {
  FakeClock({int startMs = 1733300000000}) : _now = startMs;

  int _now;
  int _seq = 0;
  final List<_FakeTimer> _timers = [];

  @override
  int nowMs() => _now;

  @override
  ClockTimer timer(Duration delay, void Function() callback) {
    final t = _FakeTimer(this, _now + delay.inMilliseconds, _seq++, callback);
    _timers.add(t);
    return t;
  }

  /// Number of timers still waiting to fire.
  int get pendingTimers => _timers.length;

  /// Due time of the earliest pending timer, or null.
  int? get nextDueMs {
    if (_timers.isEmpty) return null;
    return _ordered().first.dueMs;
  }

  /// Moves time forward by [by], firing every timer that falls due on the
  /// way (time is set to each timer's due time as it fires).
  void advance(Duration by) {
    final target = _now + by.inMilliseconds;
    while (true) {
      final due = _ordered().where((t) => t.dueMs <= target);
      if (due.isEmpty) break;
      final t = due.first;
      _now = t.dueMs;
      _fire(t);
    }
    _now = target;
  }

  /// Jumps to the earliest pending timer and fires it (plus any others due
  /// at the same instant). Returns false if no timer is pending.
  bool advanceToNextTimer() {
    final next = nextDueMs;
    if (next == null) return false;
    advance(Duration(milliseconds: next - _now));
    return true;
  }

  /// Fires timers already due at the current time.
  void fireDue() => advance(Duration.zero);

  List<_FakeTimer> _ordered() => List.of(_timers)
    ..sort((a, b) => a.dueMs != b.dueMs
        ? a.dueMs.compareTo(b.dueMs)
        : a.seq.compareTo(b.seq));

  void _fire(_FakeTimer t) {
    _timers.remove(t);
    t._active = false;
    t.callback();
  }
}

class _FakeTimer implements ClockTimer {
  _FakeTimer(this.clock, this.dueMs, this.seq, this.callback);
  final FakeClock clock;
  final int dueMs;
  final int seq;
  final void Function() callback;
  bool _active = true;

  @override
  bool get isActive => _active;

  @override
  void cancel() {
    _active = false;
    clock._timers.remove(this);
  }
}
