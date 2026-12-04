/// Live countdowns for the online screens: the reconnect banner's
/// "retrying in 4 s" and the lobby's "Room closes in 14 min".
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Rebuilds [builder] with the time left until [until] (on the local
/// clock), once a second while it is in the future. `left` is `null` when
/// [until] is `null`, and [Duration.zero] once it has passed.
class Countdown extends StatefulWidget {
  const Countdown({super.key, required this.until, required this.builder});

  final DateTime? until;
  final Widget Function(BuildContext context, Duration? left) builder;

  @override
  State<Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<Countdown> {
  Timer? _timer;
  int? _shown;

  Duration? _left() {
    final u = widget.until;
    if (u == null) return null;
    final d = u.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  void _arm() {
    _timer?.cancel();
    _timer = null;
    final left = _left();
    _shown = left == null ? null : secondsLeft(left);
    if (left == null || left == Duration.zero) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final now = _left();
      final s = now == null ? null : secondsLeft(now);
      // Only rebuild when the shown number changes.
      if (s != _shown) setState(() => _shown = s);
      if (now == null || now == Duration.zero) {
        _timer?.cancel();
        _timer = null;
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _arm();
  }

  @override
  void didUpdateWidget(Countdown old) {
    super.didUpdateWidget(old);
    if (old.until != widget.until) _arm();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _left());
}

/// Whole seconds left, rounded up (3.2 s left reads "4 s").
int secondsLeft(Duration left) => (left.inMilliseconds + 999) ~/ 1000;

/// " · retrying in 4 s", or empty when no retry is scheduled.
String _retryIn(Duration? left) {
  if (left == null || left == Duration.zero) return '';
  return ' · retrying in ${secondsLeft(left)} s';
}

/// "Reconnecting… attempt 3 · retrying in 4 s" (the parts that are known).
String reconnectingText(int attempt, Duration? left) =>
    'Reconnecting…${attempt > 0 ? ' attempt $attempt' : ''}${_retryIn(left)}';

/// The detail under "Can't reach the server": "Attempt 3 · retrying in 4 s"
/// or "Check your internet connection."
String unreachableDetail(int attempt, Duration? left) {
  final retry = _retryIn(left);
  if (attempt <= 0 && retry.isEmpty) return 'Check your internet connection.';
  final head = attempt > 0 ? 'Attempt $attempt' : 'Check your internet';
  return '$head$retry';
}

/// "Can't reach the server" (the title of the unreachable variant).
const cantReachServer = "Can't reach the server";

/// "Room closes in 14 min if nobody starts." when the room closes within
/// [roomClosingWarning], else `null`. [because] is `room.closesBecause`
/// (`idle`: the lobby is idle; `expired`: the room's age limit);
/// [postMatch] words the idle case for a rematch.
String? roomClosingText(
  Duration? left, {
  String? because,
  bool postMatch = false,
}) {
  if (left == null || left > roomClosingWarning) return null;
  final when = left < const Duration(minutes: 1)
      ? 'in less than a minute'
      : 'in ${(left.inSeconds + 59) ~/ 60} min';
  return switch (because) {
    'idle' =>
      postMatch
          ? 'Room closes $when if nobody starts a rematch.'
          : 'Room closes $when if nobody starts.',
    'expired' => 'Room closes $when (rooms last 12 hours).',
    _ => 'Room closes $when.',
  };
}

/// The lobby shows when the room closes only within this time.
const roomClosingWarning = Duration(minutes: 30);
