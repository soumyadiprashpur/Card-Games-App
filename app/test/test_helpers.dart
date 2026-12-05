import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/app.dart';
import 'package:twentynine/src/game/game_controller.dart';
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
  Duration botDelay = Duration.zero,
}) => [
  localStoreProvider.overrideWithValue(store),
  initialMatchProvider.overrideWithValue(initial),
  botDelayProvider.overrideWithValue(botDelay),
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

/// Waits until the controller is idle: the bot loop has stopped (human turn,
/// hand result, end or error) and nothing is being saved.
Future<void> settle(ProviderContainer c) async {
  final ctrl = c.read(gameProvider.notifier);
  for (var i = 0; i < 10000; i++) {
    await ctrl.idle;
    // Let any follow-up work (a re-pump, the start-up microtask) begin.
    await Future<void>.delayed(Duration.zero);
    if (ctrl.isIdle) return;
  }
  fail('the controller never became idle');
}

/// The human (S) plays like a Medium bot, acknowledging every hand result.
Future<void> playWholeMatch(ProviderContainer c) async {
  final ctrl = c.read(gameProvider.notifier);
  for (var guard = 0; guard < 5000; guard++) {
    await settle(c);
    final m = c.read(gameProvider).match!;
    if (m.awaitingHandAck) {
      await ctrl.acknowledgeHand();
      continue;
    }
    if (m.state.phase == Phase.matchEnd) return;
    expect(
      m.state.turn,
      m.humanSeat,
      reason: 'bots stop only on the human turn',
    );
    final move = botAction(m.state, const MediumBot()).move;
    expect(await ctrl.play(move), isNull);
  }
  fail('match did not finish');
}

/// Waits until [done] is true. With [ctrl], it fails as soon as the
/// controller has gone idle without [done] becoming true (nothing would
/// change any more), instead of spinning until the attempt limit.
Future<void> until(bool Function() done, {GameController? ctrl}) async {
  var idleChecks = 0;
  for (var i = 0; i < 10000; i++) {
    if (done()) return;
    if (ctrl != null && ctrl.isIdle) {
      // Let start-up work (the first bot loop) begin before giving up.
      if (++idleChecks > 3) {
        fail('the controller became idle before the condition was met');
      }
    } else {
      idleChecks = 0;
    }
    await Future<void>.delayed(Duration.zero);
  }
  fail('condition never became true');
}

/// From Home (the game picker), opens the 29 hub: the screen with "New
/// match vs bots", "Play with friends", Rules, Stats and Settings.
Future<void> open29Hub(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('game-29')));
  await tester.pumpAndSettle();
}
