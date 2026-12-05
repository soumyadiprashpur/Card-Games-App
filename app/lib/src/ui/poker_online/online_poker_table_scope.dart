/// Mounts the poker table on an online room: overrides the poker table
/// providers in a nested scope, adds the online extras (banner, connection
/// dots, turn ring, "Ready 2/4") and the host-change notice, and clears
/// results the server's hand pause has moved past.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../../online/online_room_controller.dart';
import '../../online/room_socket.dart';
import '../../poker/online_poker_table_source.dart';
import '../../poker/poker_table_source.dart';
import '../../poker/ui/poker_table_extras.dart';
import '../../table/online_table_source.dart' show matchResultDoneProvider;
import '../countdown.dart';
import '../friends/host_change_toast.dart';
import '../theme.dart';

/// The online poker commands, sent through [onlineRoomProvider].
final onlinePokerCommandsProvider = Provider<PokerCommands>(
  (ref) => OnlinePokerCommands(
    () => ref.read(onlineRoomProvider.notifier),
    () => ref.read(onlineRoomProvider),
    onResultDone: (key) => ref.read(matchResultDoneProvider.notifier).set(key),
  ),
);

/// Wraps [child] (a `PokerTableScreen`) for the online room. No bots gate:
/// the server runs the bots.
class OnlinePokerTableScope extends ConsumerStatefulWidget {
  const OnlinePokerTableScope({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<OnlinePokerTableScope> createState() =>
      _OnlinePokerTableScopeState();
}

class _OnlinePokerTableScopeState extends ConsumerState<OnlinePokerTableScope> {
  // One instance, so its state (the "Back online" flash) survives rebuilds.
  static const _banner = OnlinePokerBannerSlot();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _dropStale(ref.read(onlineRoomProvider)),
    );
  }

  void _dropStale(OnlineRoomState s) {
    if (!mounted || !pokerResultIsStale(s)) return;
    final ctrl = ref.read(onlineRoomProvider.notifier);
    // Not during a build.
    scheduleMicrotask(() {
      if (!mounted) return;
      while (pokerResultIsStale(ref.read(onlineRoomProvider))) {
        ctrl.continuePokerResult();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(onlineRoomProvider, (_, next) => _dropStale(next));
    final s = ref.watch(onlineRoomProvider);
    return HostChangeToast(
      banner: true,
      child: ProviderScope(
        overrides: [
          pokerTableModelProvider.overrideWith(
            (ref) => ref.watch(onlinePokerTableModelProvider),
          ),
          pokerCommandsProvider.overrideWith(
            (ref) => ref.watch(onlinePokerCommandsProvider),
          ),
        ],
        child: PokerTableExtras(
          banner: _banner,
          links: onlinePokerLinks(s),
          turnDeadline: onlinePokerTurnDeadline(s),
          turnLimit: s.turnLimit,
          resultNote: onlinePokerReadyNote(s),
          myTurnNote: onlinePokerMyTurnNote(s),
          child: widget.child,
        ),
      ),
    );
  }
}

/// What the action bar says on my turn when the buttons are off, as on the
/// 29 table: a bot is playing my seat (next to the "I'm back" banner), the
/// connection is down, or my move is on its way. Null: "Your turn".
String? onlinePokerMyTurnNote(OnlineRoomState s) {
  if (s.mySeatBotControlled) return 'A bot is playing for you…';
  if (!s.online) return 'Waiting to reconnect…';
  if (s.busy) return 'Sending your move…';
  return null;
}

/// How long "Back online" stays up after a reconnect.
const pokerBackOnlineFlash = Duration(milliseconds: 1500);

/// The one banner above the online poker felt, by priority: reconnecting
/// (or can't reach the server) > not connected > a host change > a bot
/// playing for me ("I'm back") > "Back online". Empty otherwise.
class OnlinePokerBannerSlot extends ConsumerStatefulWidget {
  const OnlinePokerBannerSlot({super.key});

  @override
  ConsumerState<OnlinePokerBannerSlot> createState() => _BannerSlotState();
}

class _BannerSlotState extends ConsumerState<OnlinePokerBannerSlot> {
  bool _backOnline = false;
  bool _asked = false;
  bool _sending = false;
  Timer? _flash;

  @override
  void dispose() {
    _flash?.cancel();
    super.dispose();
  }

  Future<void> _reclaim() async {
    setState(() => _sending = true);
    final err = await ref.read(onlineRoomProvider.notifier).reclaimSeat();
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
    ref.listen(onlineRoomProvider.select((s) => s.online), (was, now) {
      if (was == false && now) {
        _flash?.cancel();
        setState(() => _backOnline = true);
        _flash = Timer(pokerBackOnlineFlash, () {
          if (mounted) setState(() => _backOnline = false);
        });
      } else if (!now && _backOnline) {
        _flash?.cancel();
        setState(() => _backOnline = false);
      }
    });
    ref.listen(onlineRoomProvider.select((s) => s.mySeatBotControlled), (
      _,
      now,
    ) {
      if (!now && _asked) setState(() => _asked = false);
    });
    final s = ref.watch(onlineRoomProvider);
    final ctrl = ref.read(onlineRoomProvider.notifier);
    final commands = ref.read(pokerCommandsProvider);
    final p = s.poker;
    final me = s.mySeat;
    final myTurn = p != null && me != null && p.turnSeat == me && !p.matchOver;
    final leave = TextButton(
      key: const ValueKey('poker-banner-leave'),
      style: TextButton.styleFrom(foregroundColor: Royal.velvetDark),
      onPressed: () => commands.leave(context),
      child: const Text('Leave'),
    );
    if (s.connection == ConnectionStatus.reconnecting ||
        s.connection == ConnectionStatus.connecting) {
      final deadline = s.turnDeadlineLocal;
      final timer =
          myTurn &&
          deadline != null &&
          deadline > DateTime.now().millisecondsSinceEpoch;
      const timerNote = 'Your turn timer may still be running';
      return Countdown(
        until: s.nextRetryAt,
        builder: (context, left) => PokerCreamBanner(
          key: const ValueKey('reconnect-banner'),
          icon: s.serverUnreachable ? Icons.cloud_off : Icons.sync,
          text: s.serverUnreachable
              ? cantReachServer
              : reconnectingText(s.reconnectAttempt, left),
          detail: s.serverUnreachable
              ? [
                  unreachableDetail(s.reconnectAttempt, left),
                  if (timer) timerNote,
                ].join('. ')
              : timer
              ? timerNote
              : "You can play again once you're back.",
          actions: [
            if (s.serverUnreachable)
              FilledButton(
                key: const ValueKey('reconnect-retry'),
                style: _darkButton,
                onPressed: ctrl.reconnectNow,
                child: const Text('Retry'),
              ),
            leave,
          ],
        ),
      );
    }
    if (!s.online) {
      return PokerCreamBanner(
        key: const ValueKey('reconnect-banner'),
        icon: Icons.cloud_off,
        text: 'Not connected',
        detail: "You can play again once you're back.",
        actions: [
          FilledButton(
            key: const ValueKey('reconnect-retry'),
            style: _darkButton,
            onPressed: () => commands.retry(),
            child: const Text('Retry'),
          ),
          leave,
        ],
      );
    }
    final hostChange = HostChangeNotice.of(context);
    if (hostChange != null) return HostChangeBanner(message: hostChange);
    final out =
        p != null &&
        me != null &&
        me < p.view.busted.length &&
        p.view.busted[me];
    if (s.mySeatBotControlled && !out && !(p?.matchOver ?? false)) {
      return PokerCreamBanner(
        key: const ValueKey('takeover-banner'),
        icon: Icons.smart_toy_outlined,
        text: _asked
            ? "You'll take over at the next hand"
            : 'A bot is playing for you.',
        actions: [
          if (!_asked)
            FilledButton(
              key: const ValueKey('im-back'),
              style: _darkButton,
              onPressed: _sending ? null : _reclaim,
              child: const Text("I'm back"),
            ),
        ],
      );
    }
    if (_backOnline) {
      return const PokerCreamBanner(
        key: ValueKey('back-online'),
        icon: Icons.wifi,
        text: 'Back online',
      );
    }
    return const SizedBox.shrink();
  }
}

ButtonStyle get _darkButton => FilledButton.styleFrom(
  backgroundColor: Royal.velvetDark,
  foregroundColor: Royal.gold,
  padding: const EdgeInsets.symmetric(horizontal: 12),
);

/// A cream banner row: icon, text (+ detail), then actions. One line each
/// on a short landscape screen, so the felt keeps its room.
class PokerCreamBanner extends StatelessWidget {
  const PokerCreamBanner({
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

  @override
  Widget build(BuildContext context) {
    final short = MediaQuery.sizeOf(context).height < 400;
    return LayoutBuilder(
      builder: (context, c) {
        // Narrow (the landscape side panel): the buttons go under the text.
        final narrow = c.maxWidth < 340;
        final texts = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              text,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Royal.velvetDark,
                fontWeight: FontWeight.w700,
                fontSize: 14,
              ),
            ),
            if (detail != null && !short)
              Text(
                detail!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Royal.velvetDark, fontSize: 12),
              ),
          ],
        );
        final head = Row(
          children: [
            Icon(icon, color: Royal.velvetDark, size: short ? 18 : 24),
            const SizedBox(width: 8),
            Expanded(child: texts),
            if (!narrow)
              for (final a in actions) ...[const SizedBox(width: 4), a],
          ],
        );
        final body = Padding(
          padding: EdgeInsets.fromLTRB(
            narrow ? 8 : 12,
            short ? 2 : 4,
            6,
            short ? 2 : 4,
          ),
          child: narrow && actions.isNotEmpty
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    head,
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 4,
                      children: actions,
                    ),
                  ],
                )
              : head,
        );
        return Semantics(
          liveRegion: true,
          container: true,
          child: Material(
            color: Royal.cream,
            borderRadius: narrow ? BorderRadius.circular(10) : null,
            child: short
                ? Theme(
                    data: Theme.of(context).copyWith(
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: body,
                  )
                : body,
          ),
        );
      },
    );
  }
}
