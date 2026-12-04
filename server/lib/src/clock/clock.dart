import 'dart:async';

/// A cancellable one-shot timer created by a [Clock].
abstract interface class ClockTimer {
  void cancel();
  bool get isActive;
}

/// Time source and timer factory. Everything time-dependent in the server
/// (bot pacing, hand pause, and in S3 turn timers / grace / idle close) goes
/// through a [Clock] so tests can use [FakeClock].
abstract interface class Clock {
  /// Epoch milliseconds.
  int nowMs();

  /// Calls [callback] once after [delay]. [Duration.zero] still fires
  /// asynchronously (never inside the caller's stack).
  ClockTimer timer(Duration delay, void Function() callback);
}

/// The real clock.
class SystemClock implements Clock {
  const SystemClock();

  @override
  int nowMs() => DateTime.now().millisecondsSinceEpoch;

  @override
  ClockTimer timer(Duration delay, void Function() callback) =>
      _SystemTimer(Timer(delay, callback));
}

class _SystemTimer implements ClockTimer {
  _SystemTimer(this._t);
  final Timer _t;
  @override
  void cancel() => _t.cancel();
  @override
  bool get isActive => _t.isActive;
}
