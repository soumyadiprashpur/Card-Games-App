import 'package:engine_29/engine_29.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' show BuildContext;

import '../game/game_controller.dart';
import '../persistence/saved_match.dart';
import '../ui/table_text.dart';
import 'table_model.dart';

/// The offline match source: today's [GameController] behind the table
/// contract. It holds no logic of its own; the code here is what the table
/// widgets used to compute from the saved match themselves.
TableModel offlineTableModel(GameSession session, {required bool canSkip}) {
  final m = session.match;
  if (m == null) return TableModel.none(error: session.error);
  final shown = session.collectingState;
  final view = Engine.viewFor(shown ?? m.state, m.humanSeat);
  final collecting = shown != null;
  final r = m.state.lastHandResult;
  return TableModel(
    view: view,
    legal: (!collecting && view.turn == m.humanSeat && !m.awaitingHandAck)
        ? Engine.legalActions(m.state, m.humanSeat)
        : const [],
    collecting: collecting,
    awaitingHandAck: m.awaitingHandAck,
    busy: session.busy,
    canSkip: canSkip,
    error: session.error,
    subtitle: '${m.difficulty.label} bots',
    handResultRevealForced: r != null && resultRevealForced(r, m.log),
    labels: SeatLabels(m.humanSeat),
  );
}

/// Forwards the table's commands to the [GameController].
class OfflineMatchCommands implements MatchCommands {
  OfflineMatchCommands(this._controller, this._session);

  final GameController Function() _controller;
  final GameSession Function() _session;

  @override
  Future<String?> play(Move move) => _controller().play(move);

  @override
  Future<void> acknowledgeHand() => _controller().acknowledgeHand();

  @override
  Future<void> skip() => _controller().skipToHandEnd();

  @override
  Future<void> retry() => _controller().retry();

  @override
  void clearError() => _controller().clearError();

  @override
  Future<void> playAgain() async {
    final m = _session().match;
    if (m == null) return;
    await _controller().newMatch(m.difficulty);
  }

  @override
  void leave(BuildContext context) => context.go('/29');
}
