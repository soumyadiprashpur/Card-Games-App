import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../table/table_source.dart';

/// Everything the table widgets need, computed once per build from the
/// route's [TableModel] (never from the full match state).
class TableCtx {
  /// [held] replaces the model's view while the table keeps the finished
  /// last trick up after the hand ended (see `lastTrickRevealHold`); it is
  /// drawn like a trick collection.
  TableCtx(this.model, {SeatView? held})
    : view = held ?? model.view!,
      collecting = held != null || model.collecting,
      legal = held != null ? const [] : model.legal;

  final TableModel model;
  final SeatView view;
  final bool collecting;
  final List<Move> legal;

  bool get busy => model.busy;
  int get human => view.seat;
  SeatLabels get labels => model.labels;
  OnlineExtras? get online => model.online;
  bool get myTurn => legal.isNotEmpty;
  bool get choosingTrump => myTurn && view.phase == Phase.trumpSelect;
  bool get iAmBidder => view.bidder == human;
  bool get canCallReveal => legal.contains(const CallRevealMove());
  bool get canClaimPair => legal.contains(const ClaimPairMove());

  /// The play of the bidder's face-down 7th card, when it is legal (it is
  /// then the only card the bidder may play: a forced reveal, RULES §7.5).
  PlayCardMove? get forcedSeventh {
    final fd = view.myFaceDownCard;
    if (fd == null) return null;
    for (final mv in legal) {
      if (mv is PlayCardMove && mv.card == fd) return mv;
    }
    return null;
  }

  /// The seat whose turn it is, unless a hand result is waiting.
  int? get activeSeat =>
      collecting || model.awaitingHandAck || view.phase == Phase.matchEnd
      ? null
      : view.turn;

  int get trickNumber =>
      collecting ? view.completedTricks.length : view.trickNumber;

  String name(int seat) => labels.name(seat);
}

/// Called when the table's trick-collection animation has finished. `null`
/// offline (the controller times the collection itself); the online table
/// overrides it in its nested scope to release the room's collection hold
/// (`OnlineRoomController.setCollecting(false)`).
final trickCollectedProvider = Provider<VoidCallback?>(
  (ref) => null,
  dependencies: const [],
);

/// A match source whose seat a bot can take over (online): the table then
/// shows "I'm back", which calls [reclaimSeat]. Implemented by the online
/// [MatchCommands]; offline commands don't implement it.
abstract interface class SeatReclaimer {
  /// Asks for my seat back. Completes with `null` once the server agreed,
  /// else the reason to show.
  Future<String?> reclaimSeat();
}

/// A match source with a room to go back to after the match (online): the
/// match result then offers "Back to lobby" when [canReturnToLobby] (the
/// host). Offline commands don't implement it.
abstract interface class MatchResultExits {
  /// Whether "Back to lobby" is offered now.
  bool get canReturnToLobby;

  /// Leaves the match result for the room's lobby, without a rematch vote.
  void backToLobby(BuildContext context);
}

/// Sends a human move; shows why if it was refused.
Future<void> sendMove(BuildContext context, WidgetRef ref, Move move) async {
  final err = await ref.read(matchCommandsProvider).play(move);
  if (err != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
  }
}
