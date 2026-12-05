/// The online poker source: [OnlineRoomState] behind the poker table
/// contract ([PokerTableModel] / [PokerCommands]). See README.md here and in
/// `lib/src/online/` (the mapping tables).
///
/// The route `/proom/:code/table` renders
/// `OnlinePokerTableScope(child: PokerTableScreen())`
/// (`ui/poker_online/online_poker_table_scope.dart`), which overrides
/// [pokerTableModelProvider] / [pokerCommandsProvider] with
/// [onlinePokerTableModelProvider] / [onlinePokerCommandsProvider].
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Card;
import 'package:poker_engine/poker_engine.dart';

import '../online/online_room_controller.dart';
import '../online/protocol.dart';
import '../online/room_socket.dart';
import 'poker_routes.dart';
import 'poker_table_model.dart';
import 'ui/poker_table_extras.dart';

/// Identifies one poker match of a room: `roomId:matchNo` (the same format
/// as the 29 `matchKey`, so `matchResultDoneProvider` serves both).
String pokerMatchKey(OnlinePokerMatch m) => '${m.roomId}:${m.matchNo}';

/// "482 913".
String _grouped(String code) =>
    code.length == 6 ? '${code.substring(0, 3)} ${code.substring(3)}' : code;

/// Longest name drawn on a table plate (the lobby shows names in full).
const pokerPlateNameMax = 9;

/// [name] short enough for a plate: the first word if that fits, else the
/// first word cut with "…" ("Priya Sen" stays, "Rahulkumar Sen" →
/// "Rahulkumar", "Christopher Columbus" → "Christo…").
String plateName(String name) {
  final n = name.trim();
  if (n.length <= pokerPlateNameMax) return n;
  final first = n.split(RegExp(r'\s+')).first;
  if (first.length <= pokerPlateNameMax) return first;
  return '${first.substring(0, pokerPlateNameMax - 1)}…';
}

/// Seat names for the poker table: "You" for my seat, the players' names,
/// "Bot 3" for a bot (by seat number, since the server calls every bot
/// "Bot"), "Seat 3" for an empty seat.
List<String> onlinePokerNames(OnlineRoomState s) {
  final room = s.room;
  if (room == null) return const [];
  return [
    for (var i = 0; i < room.seats.length; i++)
      switch (room.seats[i]) {
        _ when i == s.mySeat => 'You',
        final seat when seat.isHuman => plateName(
          seat.name ?? 'Player ${i + 1}',
        ),
        final seat when seat.isBot =>
          seat.name == null || seat.name == 'Bot'
              ? 'Bot ${i + 1}'
              : plateName(seat.name!),
        _ => 'Seat ${i + 1}',
      },
  ];
}

/// The [PokerTableModel] for [s] (pure; tests call it directly).
PokerTableModel onlinePokerTableModel(OnlineRoomState s) {
  final p = s.poker;
  final room = s.room;
  final me = s.mySeat;
  if (p == null || room == null || me == null) {
    return PokerTableModel.none(
      loading: s.error == null && (s.resuming || !s.online || s.playing),
      error: s.error,
    );
  }
  final view = p.view;
  final out = view.seat >= 0 && view.seat < view.busted.length
      ? view.busted[view.seat]
      : false;
  return PokerTableModel(
    view: view,
    names: onlinePokerNames(s),
    legal: s.pokerLegal,
    pendingResults: s.pokerResults,
    resultHoleCards: s.pokerResultHoleCards,
    busy: s.busy,
    error: s.error ?? s.notice,
    subtitle: 'Room ${_grouped(room.code)}',
    // Online a busted player stays as a spectator.
    watching: out,
  );
}

/// Per seat: the connection dot (humans only).
List<PokerSeatLink?> onlinePokerLinks(OnlineRoomState s) {
  final room = s.room;
  if (room == null) return const [];
  return [
    for (var i = 0; i < room.seats.length; i++)
      switch (room.seats[i]) {
        final seat when !seat.isHuman => null,
        _ when !s.seatsConnectionKnown => PokerSeatLink.unknown,
        final seat when seat.connected && !seat.botControlled =>
          PokerSeatLink.on,
        _ => PokerSeatLink.off,
      },
  ];
}

/// The acting seat's turn deadline (local clock), while a human is on turn
/// and no result is on screen; else null.
DateTime? onlinePokerTurnDeadline(OnlineRoomState s) {
  final d = s.turnDeadlineLocal;
  if (d == null || s.currentPokerResult != null) return null;
  if (s.poker?.matchOver ?? true) return null;
  return DateTime.fromMillisecondsSinceEpoch(d);
}

/// "Ready 2/4" during the hand pause (who pressed Continue), else null.
String? onlinePokerReadyNote(OnlineRoomState s) {
  final a = s.handAck;
  if (a == null || a.needed.isEmpty) return null;
  final done = a.acked.where(a.needed.contains).length;
  return 'Ready $done/${a.needed.length}';
}

/// The online poker model, from [onlineRoomProvider].
final onlinePokerTableModelProvider = Provider<PokerTableModel>(
  (ref) => onlinePokerTableModel(ref.watch(onlineRoomProvider)),
);

/// The poker match ([pokerMatchKey]) whose final result this player is
/// done with. The room screens then move to the lobby. Wired to the same
/// provider as 29 (`matchResultDoneProvider`) by the scope.
typedef ResultDone = void Function(String key);

/// [PokerCommands] sent through the room controller.
class OnlinePokerCommands implements PokerCommands {
  OnlinePokerCommands(this._controller, this._state, {this.onResultDone});

  final OnlineRoomController Function() _controller;
  final OnlineRoomState Function() _state;

  /// Called with the finished match's [pokerMatchKey] after "Play again"
  /// (a rematch vote): the room screens then move to the lobby.
  final ResultDone? onResultDone;

  @override
  Future<String?> act(PokerMove move) => _controller().playPoker(move);

  @override
  Future<void> continueAfterResult() async =>
      _controller().continuePokerResult();

  @override
  Future<void> retry() async {
    _controller()
      ..retry()
      ..clearError()
      ..clearNotice();
  }

  /// Online a busted player watches anyway: nothing to send.
  @override
  Future<void> watch() async {}

  /// "Play again": a rematch vote, then back to the lobby (the host starts
  /// the rematch from there).
  @override
  Future<void> newMatch() async {
    final p = _state().poker;
    await _controller().rematch();
    if (p != null && p.matchOver) onResultDone?.call(pokerMatchKey(p));
  }

  /// Confirms while the match is on (and I'm still in it), leaves the room
  /// and goes to the poker friends hub (or Home with [home]).
  @override
  void leave(BuildContext context, {bool home = false}) =>
      unawaited(_leave(context, home));

  Future<void> _leave(BuildContext context, bool home) async {
    final router = GoRouter.maybeOf(context);
    final s = _state();
    final p = s.poker;
    final me = s.mySeat;
    final live = s.playing && p != null && !p.matchOver;
    if (live) {
      final out = me != null && me >= 0 && me < p.view.busted.length
          ? p.view.busted[me]
          : false;
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          key: const ValueKey('poker-leave-dialog'),
          title: const Text('Leave this game?'),
          content: Text(
            out
                ? 'You will leave the room. The others play on.'
                : 'Your chips stay on the table and a bot plays them '
                      'for the rest of the match.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Stay'),
            ),
            FilledButton(
              key: const ValueKey('poker-leave-confirm'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Leave'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await _controller().leave();
    router?.go(home ? '/' : PokerRoutes.friends);
  }
}

/// Whether [s] has a poker result that the server's pause has already
/// moved past: the pause ended (or never ran) and it is my turn, so the
/// result would only keep my buttons locked while my turn timer runs.
/// The final result of a match stays until I press Continue.
bool pokerResultIsStale(OnlineRoomState s) {
  final p = s.poker;
  if (p == null || s.pokerResults.isEmpty || p.matchOver) return false;
  return p.pauseUntil == null &&
      !p.legal.isEmpty &&
      s.online &&
      s.pending == null &&
      !s.mySeatBotControlled &&
      s.room?.status == RoomStatus.playing &&
      s.connection == ConnectionStatus.online;
}
