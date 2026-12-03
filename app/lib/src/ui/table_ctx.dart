import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../game/game_controller.dart';
import '../persistence/saved_match.dart';
import 'table_text.dart';

/// Everything the table widgets need, computed once per build.
class TableCtx {
  TableCtx({
    required this.m,
    required this.view,
    required this.busy,
    this.collecting = false,
  }) : legal = (!collecting && view.turn == m.humanSeat && !m.awaitingHandAck)
           ? Engine.legalActions(m.state, m.humanSeat)
           : const [];

  final SavedMatch m;
  final SeatView view;
  final bool busy;
  final bool collecting;
  final List<Move> legal;

  int get human => m.humanSeat;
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
      collecting || m.awaitingHandAck || view.phase == Phase.matchEnd
      ? null
      : view.turn;

  int get trickNumber =>
      collecting ? view.completedTricks.length : view.trickNumber;

  String name(int seat) => seatName(seat, human);
}

/// Sends a human move; shows why if it was refused.
Future<void> sendMove(BuildContext context, WidgetRef ref, Move move) async {
  final err = await ref.read(gameProvider.notifier).play(move);
  if (err != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(err)));
  }
}
