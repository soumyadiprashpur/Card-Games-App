import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Card;
import 'package:poker_engine/poker_engine.dart';

import 'poker_controller.dart';
import 'poker_routes.dart';
import 'poker_table_model.dart';

export 'poker_table_model.dart';

/// The offline table model for [session].
PokerTableModel offlinePokerTableModel(PokerSession session) {
  final m = session.match;
  if (m == null) {
    return PokerTableModel.none(
      error: session.error,
      loading: !session.loaded || session.busy,
    );
  }
  final s = m.state;
  final pending = m.pendingResults;
  final view = PokerEngine.viewFor(s, m.humanSeat);
  final first = pending.isEmpty ? null : pending.first;
  final resultCards = first == null
      ? const <PokerCard>[]
      : first.shownFor(m.humanSeat)?.cards ??
            (m.lastHoleHand == first.handNumber
                ? m.lastHoleCards
                : const <PokerCard>[]);
  return PokerTableModel(
    view: view,
    names: m.names,
    legal: pending.isEmpty && !session.busy && session.error == null
        ? view.legal
        : PokerLegalActions.none,
    pendingResults: pending,
    resultHoleCards: resultCards,
    busy: session.busy,
    error: session.error,
    subtitle: '${m.difficulty.label} bots',
    watching: m.watching,
  );
}

/// [PokerCommands] for the offline match.
class OfflinePokerCommands implements PokerCommands {
  OfflinePokerCommands(this._ctrl, this._session);

  final PokerController Function() _ctrl;
  final PokerSession Function() _session;

  @override
  Future<String?> act(PokerMove move) => _ctrl().act(move);

  @override
  Future<void> continueAfterResult() => _ctrl().continueAfterResult();

  @override
  Future<void> retry() => _ctrl().retry();

  @override
  Future<void> watch() => _ctrl().watchBots();

  @override
  Future<void> newMatch() async {
    final m = _session().match;
    await _ctrl().newMatch(
      m?.difficulty ?? PokerDifficulty.easy,
      seats: m?.state.config.seats ?? PokerTableArgs.defaultSeats,
    );
  }

  @override
  void leave(BuildContext context, {bool home = false}) =>
      context.go(home ? '/' : PokerRoutes.hub);
}

/// What the poker table on the current route draws. Defaults to the offline
/// match; an online route overrides it (with [pokerCommandsProvider]) in a
/// nested `ProviderScope`.
final pokerTableModelProvider = Provider<PokerTableModel>(
  (ref) => offlinePokerTableModel(ref.watch(pokerProvider)),
  dependencies: const [],
);

/// How the poker table on the current route acts (see
/// [pokerTableModelProvider]).
final pokerCommandsProvider = Provider<PokerCommands>(
  (ref) => OfflinePokerCommands(
    () => ref.read(pokerProvider.notifier),
    () => ref.read(pokerProvider),
  ),
  dependencies: const [],
);
