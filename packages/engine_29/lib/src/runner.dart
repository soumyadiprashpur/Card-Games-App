import 'bots.dart';
import 'engine.dart';
import 'moves.dart';
import 'rng.dart';
import 'state.dart';

/// The action a bot takes for the seat on turn. Deterministic: the same
/// state always gives the same action (its random source comes from the
/// match seed, state version and seat), so a resumed game replays exactly.
GameAction botAction(MatchState s, Bot bot) {
  final seat = s.turn!;
  final legal = Engine.legalActions(s, seat);
  final move = bot.choose(
    Engine.viewFor(s, seat),
    legal,
    botRng(s.matchSeed, s.stateVersion, seat),
  );
  return GameAction(
    seat: seat,
    move: move,
    actionId: 'bot-${s.stateVersion}',
    expectedVersion: s.stateVersion,
  );
}

/// Plays bots for every seat until the match ends (or [maxActions]).
/// Used by tests and simulations.
MatchState playOut(MatchState s, List<Bot> bots, {int maxActions = 100000}) {
  for (var i = 0; i < maxActions && s.phase != Phase.matchEnd; i++) {
    final action = botAction(s, bots[s.turn!]);
    final r = Engine.apply(s, action);
    if (r is Rejected) {
      throw StateError('Bot chose an illegal move: $action -> $r');
    }
    s = (r as Accepted).state;
  }
  return s;
}
