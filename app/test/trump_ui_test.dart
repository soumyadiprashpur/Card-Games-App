import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/game/game_controller.dart';
import 'package:twentynine/src/game/providers.dart';
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/ui/playing_card.dart';
import 'package:twentynine/src/ui/table_text.dart';

import 'test_helpers.dart';

// ------------------------------------------------------------ state builders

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

final trumpBack = find.byWidgetPredicate(
  (w) => w is CardBack && w.label == 'Trump card, face down',
);

void main() {
  testWidgets('bidder sees their own trump with "Only you know"', (
    tester,
  ) async {
    final s = find2(
      (seed) => playUntil(
        southBids(seed, TrumpChoice.hearts),
        (s) => s.turn == Seats.south,
      ),
    );
    await openTable(tester, s);
    expect(find.text('TRUMP'), findsOneWidget);
    expect(find.text('Only you know'), findsOneWidget);
    expect(find.text('only you'), findsOneWidget); // top-bar chip
    expect(find.text('Hearts'), findsWidgets);
    expect(find.text('Revealed to everyone'), findsNothing);
    expect(find.byType(CardBack), findsWidgets); // won-trick piles only
    expect(trumpBack, findsNothing);
  });

  testWidgets('after a reveal the slot says "Revealed to everyone"', (
    tester,
  ) async {
    final s = botRevealedThenSouth(TrumpChoice.hearts);
    await openTable(tester, s);
    final who = seatName(s.revealedBy!, Seats.south);
    expect(find.text('Revealed to everyone'), findsOneWidget);
    expect(
      find.text('by $who · trick ${s.revealTrick}'),
      findsOneWidget,
      reason: 'names who revealed and when',
    );
    expect(find.text('everyone'), findsOneWidget); // top-bar chip
    expect(find.text('Only you know'), findsNothing);
  });

  testWidgets('a non-bidder sees a face-down TRUMP card', (tester) async {
    final s = eastBidsUntilSouthDoubles(4, TrumpChoice.spades);
    expect(s.turn, Seats.south);
    await openTable(tester, s);
    expect(find.text('TRUMP · hidden'), findsOneWidget);
    expect(find.text('East chose'), findsOneWidget);
    expect(find.text('Trump: hidden'), findsOneWidget);
    expect(trumpBack, findsOneWidget);
    expect(find.text('Only you know'), findsNothing);
    expect(find.text('Spades'), findsNothing);
    // Doubling is a card on the felt; "No double" is the default.
    expect(find.text('Double the contract?'), findsOneWidget);
    await tester.tap(find.text('No double'));
    await tester.pump();
    final m = containerOf(tester).read(gameProvider).match!;
    expect(m.log.first.move, const NoDoubleMove());
    await letBotsPlay(tester); // let the bots finish their turns
  });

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

  testWidgets('Reveal trump button + confirm sends CallRevealMove', (
    tester,
  ) async {
    final s = southCanCall();
    await openTable(tester, s);
    expect(find.textContaining('reveal trump'), findsOneWidget); // prompt
    await tester.tap(find.text('Reveal trump'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Reveal trump?'), findsOneWidget);
    expect(find.textContaining('Everyone will see it'), findsOneWidget);
    await tester.tap(find.text('Reveal'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final m = containerOf(tester).read(gameProvider).match!;
    expect(m.log.last.move, const CallRevealMove());
    expect(m.log.last.seat, Seats.south);
    expect(find.text('Revealed to everyone'), findsOneWidget);
    expect(find.textContaining('You revealed trump'), findsOneWidget);
    expect(
      find.textContaining(
        RegExp('you must play a Hearts card|No Hearts: play any card'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('tapping the TRUMP slot opens the reveal confirmation', (
    tester,
  ) async {
    final s = southCanCall();
    await openTable(tester, s);
    await tester.tap(find.text('Tap to reveal'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final c = containerOf(tester);
    expect(c.read(gameProvider).match!.log, isEmpty);
    await tester.tap(find.text('Tap to reveal'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Reveal'));
    await tester.pump();
    expect(c.read(gameProvider).match!.log.single.move, const CallRevealMove());
  });

  testWidgets('a bot reveal shows a banner naming the revealer', (
    tester,
  ) async {
    final s = find2(
      (seed) => playUntil(
        southBids(seed, TrumpChoice.hearts),
        (s) => s.turn != Seats.south && canCall(s, s.turn!),
      ),
    );
    final who = seatName(s.turn!, Seats.south);
    await openTable(tester, s, thinker: revealingThinker);
    var seen = false;
    for (var i = 0; i < 20 && !seen; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      seen = find.text('$who revealed trump: ♥︎ Hearts').evaluate().isNotEmpty;
    }
    expect(seen, isTrue, reason: 'banner names $who');
    expect(find.text('Revealed to everyone'), findsOneWidget);
    // The banner goes away after about 2.5 s.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('revealed trump:'), findsNothing);
  });

  testWidgets('a Joker reveal shows "No trump"', (tester) async {
    final s = botRevealedThenSouth(TrumpChoice.joker);
    expect(s.trumpRevealed, isTrue);
    await openTable(tester, s);
    expect(find.text('NO\nTRUMP'), findsOneWidget);
    expect(find.text('Revealed · Joker'), findsOneWidget);
    expect(find.text('No trump'), findsOneWidget); // chip
  });

  testWidgets('forced 7th card: the slot plays it', (tester) async {
    final s = find2(
      (seed) => playUntil(southBids(seed, TrumpChoice.seventhCard), (s) {
        if (s.turn != Seats.south) return false;
        final legal = Engine.legalActions(s, Seats.south);
        return s.trickNumber < 8 &&
            legal.length == 1 &&
            legal.single == PlayCardMove(s.faceDown!) &&
            !s.trumpRevealed;
      }),
    );
    await openTable(tester, s);
    final card = cardText(s.faceDown!);
    expect(
      find.text('You must reveal and play your 7th card ($card)'),
      findsOneWidget,
    );
    await tester.tap(find.text('Tap: play your 7th card ($card)'));
    await tester.pump();
    final m = containerOf(tester).read(gameProvider).match!;
    expect(m.log.single.move, PlayCardMove(s.faceDown!));
    expect(m.state.revealForced, isTrue);
  });

  testWidgets('Last trick dialog shows the cards and the winner', (
    tester,
  ) async {
    final s = find2(
      (seed) => playUntil(
        southBids(seed, TrumpChoice.clubs),
        (s) => s.turn == Seats.south && s.completedTricks.length >= 2,
      ),
    );
    await openTable(tester, s);
    await tester.tap(find.text('Last trick'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final t = s.completedTricks.last;
    expect(
      find.text('Last trick (trick ${s.completedTricks.length})'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Won by ${seatName(t.winner, Seats.south)} · '
        '${t.points} ${t.points == 1 ? 'pt' : 'pts'}',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('Won by'), findsNothing);
  });

  for (final size in const [
    Size(360, 740),
    Size(412, 915),
    Size(740, 360),
    Size(915, 412),
  ]) {
    testWidgets('trump slot states lay out at $size', (tester) async {
      final states = [
        southCanCall(),
        botRevealedThenSouth(TrumpChoice.hearts),
        botRevealedThenSouth(TrumpChoice.joker),
        botRevealedThenSouth(TrumpChoice.seventhCard),
        find2(
          (seed) => playUntil(
            southBids(seed, TrumpChoice.seventhCard),
            (s) => s.turn == Seats.south && s.faceDown != null,
          ),
        ),
        eastBidsUntilSouthDoubles(4, TrumpChoice.spades),
      ];
      for (final s in states) {
        await openTable(tester, s, size: size);
        expect(find.textContaining('TRUMP'), findsWidgets);
        expect(tester.takeException(), isNull, reason: '$size ${s.phase}');
        await tester.pumpWidget(const SizedBox());
      }
    });
  }
}
