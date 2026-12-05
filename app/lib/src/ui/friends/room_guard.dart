/// Wraps the room routes (29: `/room/:code` lobby and `/room/:code/table`;
/// poker: `/proom/:code` and `/proom/:code/table`): connects (resuming a
/// saved room), follows the room between the lobby and the table, moves to
/// the other game's routes when the room turns out to be of that game (a
/// code joined from the wrong hub, or "Rejoin room" at launch when the game
/// is not known yet), and leaves to the game's friends hub with a message
/// when the room is gone for this player (kicked, closed, replaced, upgrade
/// required).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../online/online_providers.dart';
import '../../online/online_room_controller.dart';
import '../../online/protocol.dart';
import '../../online/room_socket.dart';
import '../../poker/online_poker_table_source.dart' show pokerMatchKey;
import '../../poker/poker_routes.dart';
import '../../table/online_table_source.dart'
    show matchKey, matchResultDoneProvider;
import 'friends_providers.dart';

/// Where the room screens should be for [s], or null to stay. [onTable] is
/// the current route. [resultDone] is the match (`matchKey`) whose final
/// result this player has finished with (Rematch or Back to lobby).
///
/// The paths depend on the room's game ([roomLobbyPath]): a poker room
/// answers `/proom/...`. Being on the other game's route is handled by
/// [RoomGuard] (it compares the route's game with `room.game`).
String? roomRouteFor(
  OnlineRoomState s, {
  required bool onTable,
  String? resultDone,
}) {
  final room = s.room;
  if (room == null) return null;
  final lobby = roomLobbyPath(room.code, game: room.game);
  final table = '$lobby/table';
  if (room.status == RoomStatus.playing) return onTable ? null : table;
  if (room.status != RoomStatus.lobby || !onTable) return null;
  if (room.isPoker) {
    // As for 29: the final result stays until my rematch vote (or the
    // local done flag), then the lobby.
    final p = s.poker;
    if (p == null) return lobby;
    if (p.matchOver &&
        (!s.awaitingRematchVote || resultDone == pokerMatchKey(p))) {
      return lobby;
    }
    return null;
  }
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

/// The lobby route of room [code]: `/room/<code>` (29) or `/proom/<code>`
/// (poker). The table is the lobby path plus `/table`.
String roomLobbyPath(String code, {OnlineGame game = OnlineGame.twentyNine}) =>
    game == OnlineGame.poker ? '/proom/$code' : '/room/$code';

/// The "Play with friends" hub of [game].
String friendsHubPath(OnlineGame game) =>
    game == OnlineGame.poker ? PokerRoutes.friends : '/friends';

class RoomGuard extends ConsumerStatefulWidget {
  const RoomGuard({
    super.key,
    required this.code,
    required this.onTable,
    required this.child,
    this.game = OnlineGame.twentyNine,
  });

  /// The code in the route.
  final String code;
  final bool onTable;

  /// The game of the route (`/room` 29, `/proom` poker).
  final OnlineGame game;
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
      ref.read(rejoinGameProvider.notifier).set(null);
      if (exit.kind != RoomExitKind.left && exit.message.isNotEmpty) {
        ref.read(friendsNoticeProvider.notifier).set(exit.message);
      }
      ref.read(onlineRoomProvider.notifier).clearExit();
      _go(friendsHubPath(widget.game));
      return;
    }
    final room = s.room;
    if (room == null) return;
    ref.read(rejoinCodeProvider.notifier).set(room.code);
    ref.read(rejoinGameProvider.notifier).set(room.game);
    var next = roomRouteFor(
      s,
      onTable: widget.onTable,
      resultDone: ref.read(matchResultDoneProvider),
    );
    if (next == null &&
        (room.code != widget.code || room.game != widget.game)) {
      final lobby = roomLobbyPath(room.code, game: room.game);
      next = widget.onTable ? '$lobby/table' : lobby;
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
