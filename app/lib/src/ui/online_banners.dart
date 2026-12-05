import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../table/table_source.dart';
import 'countdown.dart';
import 'friends/host_change_toast.dart';
import 'table_ctx.dart';
import 'theme.dart';

/// How long "Back online" stays up after a reconnect (app.md §3.5).
const backOnlineFlash = Duration(milliseconds: 1500);

/// The one banner in the slot above the online table (app.md §3.5, §7),
/// by priority: reconnecting > an error > not connected > a host change
/// (for a few seconds) > a bot playing for me ("I'm back") > "Back online". [errorBanner] draws the error
/// (the table's cream `ErrorBanner`).
class OnlineBannerSlot extends StatefulWidget {
  const OnlineBannerSlot({
    super.key,
    required this.model,
    required this.errorBanner,
  });
  final TableModel model;
  final Widget Function(String error) errorBanner;

  @override
  State<OnlineBannerSlot> createState() => _OnlineBannerSlotState();
}

class _OnlineBannerSlotState extends State<OnlineBannerSlot> {
  bool _backOnline = false;
  Timer? _flash;

  ConnectionStatus? get _status => widget.model.online?.connection;

  bool _connected(ConnectionStatus? s) =>
      s == ConnectionStatus.online || s == ConnectionStatus.slow;

  @override
  void didUpdateWidget(OnlineBannerSlot old) {
    super.didUpdateWidget(old);
    final was = old.model.online?.connection;
    final now = _status;
    if (was != null && !_connected(was) && _connected(now)) {
      _flash?.cancel();
      _backOnline = true;
      _flash = Timer(backOnlineFlash, () {
        if (mounted) setState(() => _backOnline = false);
      });
    } else if (!_connected(now) && _backOnline) {
      _flash?.cancel();
      _backOnline = false;
    }
  }

  @override
  void dispose() {
    _flash?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.model;
    final online = m.online;
    final view = m.view;
    if (online == null) {
      return m.error == null
          ? const SizedBox.shrink()
          : widget.errorBanner(m.error!);
    }
    final myTurn = view != null && view.turn == view.seat && !m.matchOver;
    if (online.connection == ConnectionStatus.reconnecting) {
      final deadline = online.turnDeadline;
      return ReconnectBanner(
        offline: false,
        timerRunning:
            myTurn && deadline != null && deadline.isAfter(DateTime.now()),
        attempt: online.reconnectAttempt,
        nextRetryAt: online.nextRetryAt,
        unreachable: online.serverUnreachable,
      );
    }
    if (m.error != null) return widget.errorBanner(m.error!);
    if (online.connection == ConnectionStatus.offline) {
      return const ReconnectBanner(offline: true);
    }
    final hostChange = HostChangeNotice.of(context);
    if (hostChange != null) return HostChangeBanner(message: hostChange);
    if (view != null && online.seat(view.seat).botControlled) {
      return const TakeoverBanner();
    }
    if (_backOnline) return const _BackOnline();
    return const SizedBox.shrink();
  }
}

/// A cream banner row: icon, text, then actions (they wrap under the text
/// on a narrow screen rather than squeezing it).
class _CreamBanner extends StatelessWidget {
  const _CreamBanner({
    super.key,
    required this.icon,
    required this.text,
    this.detail,
    this.actions = const [],
  });
  final IconData icon;
  final String text;
  final String? detail;
  final List<Widget> actions;

  /// Below this screen height (a short landscape phone) the banner keeps
  /// to one line with 40-tall buttons, so the table under it keeps room.
  static const shortScreen = 320.0;

  @override
  Widget build(BuildContext context) {
    final short = MediaQuery.sizeOf(context).height < shortScreen;
    final row = _row(short);
    return Semantics(
      liveRegion: true,
      container: true,
      child: Material(
        color: Royal.cream,
        child: short
            ? Theme(
                data: Theme.of(context).copyWith(
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: row,
              )
            : row,
      ),
    );
  }

  Widget _row(bool short) => Padding(
    padding: EdgeInsets.fromLTRB(12, short ? 2 : 4, 6, short ? 2 : 4),
    child: Row(
      children: [
        Icon(icon, color: Royal.velvetDark),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                text,
                maxLines: short ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Royal.velvetDark,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
              if (detail != null)
                Text(
                  detail!,
                  maxLines: short ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Royal.velvetDark, fontSize: 12),
                ),
            ],
          ),
        ),
        for (final a in actions) ...[const SizedBox(width: 4), a],
      ],
    ),
  );
}

ButtonStyle get _darkButton => FilledButton.styleFrom(
  backgroundColor: Royal.velvetDark,
  foregroundColor: Royal.gold,
  padding: const EdgeInsets.symmetric(horizontal: 12),
);

/// "Reconnecting… attempt 3 · retrying in 4 s" while the socket is down
/// (the countdown ticks), or "Can't reach the server" with Retry when the
/// last attempt could not reach the server at all. Input is frozen (the
/// source sends no legal moves). Leave is always offered.
class ReconnectBanner extends ConsumerWidget {
  const ReconnectBanner({
    super.key,
    required this.offline,
    this.timerRunning = false,
    this.attempt = 0,
    this.nextRetryAt,
    this.unreachable = false,
  });

  /// Not trying any more (stopped / no internet) rather than reconnecting.
  final bool offline;

  /// It was my turn, with time left: my turn timer may still be running
  /// on the server (we can't tell whether the server is up).
  final bool timerRunning;

  /// The reconnect attempt (0: unknown) and when the next one starts.
  final int attempt;
  final DateTime? nextRetryAt;

  /// The server could not be reached at all (vs. a dropped socket).
  final bool unreachable;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final commands = ref.read(matchCommandsProvider);
    const timerNote = 'Your turn timer may still be running';
    return Countdown(
      until: offline ? null : nextRetryAt,
      builder: (context, left) => _CreamBanner(
        key: const ValueKey('reconnect-banner'),
        icon: offline || unreachable ? Icons.cloud_off : Icons.sync,
        text: offline
            ? 'Not connected'
            : unreachable
            ? cantReachServer
            : reconnectingText(attempt, left),
        detail: unreachable && !offline
            ? [
                unreachableDetail(attempt, left),
                if (timerRunning) timerNote,
              ].join('. ')
            : timerRunning
            ? timerNote
            : "You can play again once you're back.",
        actions: [
          if (offline || unreachable)
            FilledButton(
              key: const ValueKey('reconnect-retry'),
              style: _darkButton,
              onPressed: commands.retry,
              child: const Text('Retry'),
            ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Royal.velvetDark),
            onPressed: () => commands.leave(context),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
  }
}

/// A bot is playing my seat (I timed out or was away): "I'm back" asks for
/// it back; control returns at the next trick boundary (app.md §3.4).
class TakeoverBanner extends ConsumerStatefulWidget {
  const TakeoverBanner({super.key});

  @override
  ConsumerState<TakeoverBanner> createState() => _TakeoverBannerState();
}

class _TakeoverBannerState extends ConsumerState<TakeoverBanner> {
  bool _asked = false;
  bool _sending = false;

  Future<void> _reclaim() async {
    final commands = ref.read(matchCommandsProvider);
    if (commands is! SeatReclaimer) return;
    setState(() => _sending = true);
    final err = await (commands as SeatReclaimer).reclaimSeat();
    if (!mounted) return;
    setState(() {
      _sending = false;
      _asked = err == null;
    });
    if (err != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final canReclaim = ref.watch(matchCommandsProvider) is SeatReclaimer;
    return _CreamBanner(
      key: const ValueKey('takeover-banner'),
      icon: Icons.smart_toy_outlined,
      text: _asked
          ? "You'll take over after this trick"
          : 'A bot is playing for you.',
      actions: [
        if (canReclaim && !_asked)
          FilledButton(
            key: const ValueKey('im-back'),
            style: _darkButton,
            onPressed: _sending ? null : _reclaim,
            child: const Text("I'm back"),
          ),
      ],
    );
  }
}

class _BackOnline extends StatelessWidget {
  const _BackOnline();

  @override
  Widget build(BuildContext context) => const _CreamBanner(
    key: ValueKey('back-online'),
    icon: Icons.wifi,
    text: 'Back online',
  );
}
