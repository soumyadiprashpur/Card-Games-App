import 'bots.dart';
import 'engine.dart';
import 'moves.dart';
import 'rng.dart';
import 'state.dart';

/// The action a bot takes for the seat on turn. Deterministic: the same
/// state always gives the same action (its random source comes from the
/// match seed, state version and seat), so a resumed game replays exactly.
PokerAction pokerBotAction(PokerState s, PokerBot bot) {
  final seat = s.turn!;
  final view = PokerEngine.viewFor(s, seat);
  final move = bot.choose(
      view, view.legal, pokerBotRng(s.matchSeed, s.stateVersion, seat));
  return PokerAction(
    seat: seat,
    move: move,
    actionId: 'bot-${s.stateVersion}',
    expectedVersion: s.stateVersion,
  );
}

/// Plays bots for every seat until the match ends (or [maxActions]).
/// Used by tests and simulations.
PokerState playOutPoker(PokerState s, List<PokerBot> bots,
    {int maxActions = 1000000}) {
  for (var i = 0; i < maxActions && s.phase != PokerPhase.matchEnd; i++) {
    final action = pokerBotAction(s, bots[s.turn!]);
    final r = PokerEngine.apply(s, action);
    if (r is PokerRejected) {
      throw StateError('Bot chose an illegal move: $action -> $r');
    }
    s = (r as PokerAccepted).state;
  }
  return s;
}
