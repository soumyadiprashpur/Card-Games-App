/// Wraps the room routes (`/room/:code` lobby and `/room/:code/table`):
/// connects (resuming a saved room), follows the room between the lobby and
/// the table, and leaves to the hub with a message when the room is gone
/// for this player (kicked, closed, replaced, upgrade required).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../online/online_providers.dart';
import '../../online/online_room_controller.dart';
import '../../online/protocol.dart';
import '../../online/room_socket.dart';
import '../../table/online_table_source.dart'
    show matchKey, matchResultDoneProvider;
import 'friends_providers.dart';

/// Where the room screens should be for [s], or null to stay. [onTable] is
/// the current route. [resultDone] is the match (`matchKey`) whose final
/// result this player has finished with (Rematch or Back to lobby).
String? roomRouteFor(
  OnlineRoomState s, {
  required bool onTable,
  String? resultDone,
}) {
  final room = s.room;
  if (room == null) return null;
  final lobby = '/room/${room.code}';
  final table = '$lobby/table';
  if (room.status == RoomStatus.playing) return onTable ? null : table;
  if (room.status != RoomStatus.lobby || !onTable) return null;
  // Lobby status while on the table: the match ended. Stay on its result
  // until this player votes for a rematch (the server resets every `ready`
  // at match end, so `awaitingRematchVote` turns false with my vote) or
  // (the host) goes back to the lobby. The local done flag ([resultDone])
  // also covers the moment before the server's room update arrives.
  final m = s.match;
  if (m == null) return lobby;
  if (m.matchOver && (!s.awaitingRematchVote || resultDone == matchKey(m))) {
    return lobby;
  }
  // A lobby snapshot racing ahead of the final state: stay.
  return null;
}

class RoomGuard extends ConsumerStatefulWidget {
  const RoomGuard({
    super.key,
    required this.code,
    required this.onTable,
    required this.child,
  });

  /// The code in the route.
  final String code;
  final bool onTable;
  final Widget child;

  @override
  ConsumerState<RoomGuard> createState() => _RoomGuardState();
}

class _RoomGuardState extends ConsumerState<RoomGuard> {
  late final AppLifecycleListener _lifecycle;
  bool _leaving = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () => ref.read(onlineRoomProvider.notifier).reconnectNow(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    if (!mounted) return;
    final s = ref.read(onlineRoomProvider);
    _react(s);
    if (_leaving || !mounted) return;
    if (s.connection == ConnectionStatus.idle ||
        s.connection == ConnectionStatus.stopped ||
        (!s.inRoom && !s.connection.isTerminal)) {
      try {
        // The hello carries the name: load the identity first.
        await ref.read(identityProvider.future);
      } on Object {
        // Connect anyway; the server shows a default name.
      }
      if (!mounted) return;
      await ref.read(onlineRoomProvider.notifier).connect();
    }
  }

  void _react(OnlineRoomState s) {
    if (_leaving || !mounted) return;
    final exit = s.exit;
    if (exit != null) {
      _leaving = true;
      ref.read(rejoinCodeProvider.notifier).set(null);
      if (exit.kind != RoomExitKind.left && exit.message.isNotEmpty) {
        ref.read(friendsNoticeProvider.notifier).set(exit.message);
      }
      ref.read(onlineRoomProvider.notifier).clearExit();
      _go('/friends');
      return;
    }
    final room = s.room;
    if (room == null) return;
    ref.read(rejoinCodeProvider.notifier).set(room.code);
    var next = roomRouteFor(
      s,
      onTable: widget.onTable,
      resultDone: ref.read(matchResultDoneProvider),
    );
    if (next == null && room.code != widget.code) {
      next = widget.onTable ? '/room/${room.code}/table' : '/room/${room.code}';
    }
    if (next != null) {
      _leaving = true;
      _go(next);
    }
  }

  void _go(String location) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.go(location);
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<OnlineRoomState>(onlineRoomProvider, (_, next) => _react(next));
    ref.listen<String?>(
      matchResultDoneProvider,
      (_, _) => _react(ref.read(onlineRoomProvider)),
    );
    return widget.child;
  }
}
