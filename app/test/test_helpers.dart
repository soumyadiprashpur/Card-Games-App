import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/app.dart';
import 'package:twentynine/src/game/providers.dart';
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/persistence/saved_match.dart';

const portrait = Size(390, 844);

/// Runs bots inline. The Hard bot's full search is swapped for the Medium
/// bot so whole-match tests stay fast; [Difficulty.botFor] is unit-tested.
Future<GameAction> fastThinker(MatchState s, Bot bot) async =>
    botAction(s, bot is HardBot ? const MediumBot() : bot);

/// Overrides that make bots instant and synchronous.
List<Override> testOverrides(
  MemoryLocalStore store, {
  SavedMatch? initial,
  BotThinker thinker = fastThinker,
  Duration trickPause = Duration.zero,
  Duration revealPause = Duration.zero,
}) => [
  localStoreProvider.overrideWithValue(store),
  initialMatchProvider.overrideWithValue(initial),
  botDelayProvider.overrideWithValue(Duration.zero),
  trickPauseProvider.overrideWithValue(trickPause),
  revealPauseProvider.overrideWithValue(revealPause),
  botThinkerProvider.overrideWithValue(thinker),
];

Widget appWith(
  MemoryLocalStore store, {
  SavedMatch? initial,
  BotThinker thinker = fastThinker,
  Duration trickPause = Duration.zero,
}) => ProviderScope(
  overrides: testOverrides(
    store,
    initial: initial,
    thinker: thinker,
    trickPause: trickPause,
  ),
  child: const TwentyNineApp(),
);

void setScreen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

/// Pumps frames until the bots stop (the human must act, or a result shows).
Future<void> letBotsPlay(WidgetTester tester) async {
  for (var i = 0; i < 300; i++) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

SavedMatch saved(MatchState s, {int? acknowledgedHand}) => SavedMatch(
  state: s,
  log: const [],
  acknowledgedHand: acknowledgedHand ?? 0,
  difficulty: Difficulty.easy,
  humanSeat: Seats.south,
  statsRecorded: false,
);

MatchState apply(MatchState s, int seat, Move m) => (Engine.apply(
  s,
  GameAction(
    seat: seat,
    move: m,
    actionId: 'x',
    expectedVersion: s.stateVersion,
  ),
) as Accepted).state;

/// Applies the bot move for whoever is on turn.
MatchState step(MatchState s, [Bot bot = const EasyBot()]) =>
    apply(s, s.turn!, botAction(s, bot).move);

ProviderContainer containerOf(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));
