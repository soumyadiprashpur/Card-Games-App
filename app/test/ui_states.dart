// Table positions shared by the UI tests (trump_ui_test, layout_test).
import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/game/providers.dart';
import 'package:twentynine/src/persistence/local_store.dart';

import 'test_helpers.dart';

/// Dealer W: South wins the bid at 16, chooses [choice]; nobody doubles.
/// Play starts with East on turn.
MatchState southBids(int seed, TrumpChoice choice) {
  var s = Engine.newMatch(matchSeed: seed, firstDealer: Seats.west);
  s = apply(s, Seats.south, const BidMove(16));
  s = apply(s, Seats.east, const PassMove());
  s = apply(s, Seats.north, const PassMove());
  s = apply(s, Seats.west, const PassMove());
  s = apply(s, Seats.south, ChooseTrumpMove(choice));
  s = apply(s, Seats.east, const NoDoubleMove());
  return apply(s, Seats.west, const NoDoubleMove());
}

/// Dealer W: East wins the bid at 16 and chooses [choice]. North declines
/// to double; South (the human) is next to decide.
MatchState eastBidsUntilSouthDoubles(int seed, TrumpChoice choice) {
  var s = Engine.newMatch(matchSeed: seed, firstDealer: Seats.west);
  s = apply(s, Seats.south, const PassMove());
  s = apply(s, Seats.east, const BidMove(16));
  s = apply(s, Seats.north, const PassMove());
  s = apply(s, Seats.west, const PassMove());
  s = apply(s, Seats.east, ChooseTrumpMove(choice));
  return apply(s, Seats.north, const NoDoubleMove());
}

/// East bid and chose [choice]; nobody doubled; play is under way.
MatchState eastBidsPlay(int seed, TrumpChoice choice) => apply(
  eastBidsUntilSouthDoubles(seed, choice),
  Seats.south,
  const NoDoubleMove(),
);

/// One move by whoever is on turn, never calling for a reveal.
MatchState stepNoReveal(MatchState s) {
  final legal = Engine.legalActions(s, s.turn!);
  var mv = botAction(s, const EasyBot()).move;
  if (mv is CallRevealMove) mv = legal.firstWhere((m) => m is PlayCardMove);
  return apply(s, s.turn!, mv);
}

/// Plays on (no reveals) from [s] until [stop] holds, within the same hand.
MatchState? playUntil(MatchState s, bool Function(MatchState) stop) {
  final hand = s.handNumber;
  while (s.phase == Phase.play && s.handNumber == hand) {
    if (stop(s)) return s;
    s = stepNoReveal(s);
  }
  return null;
}

bool canCall(MatchState s, int seat) =>
    s.turn == seat &&
    Engine.legalActions(s, seat).contains(const CallRevealMove());

/// Searches seeds for a position; fails the test if none is found.
MatchState find2(MatchState? Function(int seed) attempt) {
  for (var seed = 1; seed < 400; seed++) {
    final s = attempt(seed);
    if (s != null) return s;
  }
  fail('no seed gives the wanted position');
}

/// South bid [choice]; a bot seat called for a reveal; play continues to
/// South's turn.
MatchState botRevealedThenSouth(TrumpChoice choice) => find2((seed) {
  final at = playUntil(
    southBids(seed, choice),
    (s) => s.turn != Seats.south && canCall(s, s.turn!),
  );
  if (at == null) return null;
  final revealed = apply(at, at.turn!, const CallRevealMove());
  return playUntil(revealed, (s) => s.turn == Seats.south);
});

/// South bid hearts and holds it privately; South to play with East's card
/// already on the table (the crowded case for the TRUMP slot).
MatchState southPrivateWithEastCard() => find2(
  (seed) => playUntil(
    southBids(seed, TrumpChoice.hearts),
    (s) =>
        s.turn == Seats.south &&
        s.currentTrick.any((p) => p.seat == Seats.east) &&
        s.currentTrick.any((p) => p.seat == Seats.north),
  ),
);

/// East bid hearts; South may call for a reveal now.
MatchState southCanCall() => find2((seed) {
  var s = Engine.newMatch(matchSeed: seed, firstDealer: Seats.west);
  s = apply(s, Seats.south, const PassMove());
  s = apply(s, Seats.east, const BidMove(16));
  s = apply(s, Seats.north, const PassMove());
  s = apply(s, Seats.west, const PassMove());
  s = apply(s, Seats.east, const ChooseTrumpMove(TrumpChoice.hearts));
  s = apply(s, Seats.north, const NoDoubleMove());
  s = apply(s, Seats.south, const NoDoubleMove());
  return playUntil(s, (s) => canCall(s, Seats.south));
});

/// South chose the 7th card and must play it now (a forced reveal).
MatchState southForcedSeventh() => find2(
  (seed) => playUntil(southBids(seed, TrumpChoice.seventhCard), (s) {
    if (s.turn != Seats.south) return false;
    final legal = Engine.legalActions(s, Seats.south);
    return s.trickNumber < 8 &&
        legal.length == 1 &&
        legal.single == PlayCardMove(s.faceDown!) &&
        !s.trumpRevealed;
  }),
);

/// South chose the 7th card; it is still face down and South is on turn.
MatchState southSeventhPrivate() => find2(
  (seed) => playUntil(
    southBids(seed, TrumpChoice.seventhCard),
    (s) => s.turn == Seats.south && s.faceDown != null,
  ),
);

/// South won the bid; the trump picker is up.
MatchState southPicking() {
  var s = Engine.newMatch(matchSeed: 4, firstDealer: Seats.west);
  s = apply(s, Seats.south, const BidMove(16));
  s = apply(s, Seats.east, const PassMove());
  s = apply(s, Seats.north, const PassMove());
  return apply(s, Seats.west, const PassMove());
}

/// The auction, with South to bid after West opened.
MatchState southAuction() {
  final s = Engine.newMatch(matchSeed: 4, firstDealer: Seats.north);
  return apply(s, Seats.west, const BidMove(16));
}

/// A thinker whose bots call for a reveal whenever they may.
Future<GameAction> revealingThinker(MatchState s, Bot bot) async {
  if (Engine.legalActions(s, s.turn!).contains(const CallRevealMove())) {
    return GameAction(
      seat: s.turn!,
      move: const CallRevealMove(),
      actionId: 'r-${s.stateVersion}',
      expectedVersion: s.stateVersion,
    );
  }
  return botAction(s, const EasyBot());
}

Future<void> openTable(
  WidgetTester tester,
  MatchState s, {
  BotThinker thinker = fastThinker,
  Size size = portrait,
}) async {
  setScreen(tester, size);
  await tester.pumpWidget(
    appWith(MemoryLocalStore(), initial: saved(s), thinker: thinker),
  );
  await tester.pump();
}
