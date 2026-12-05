// Shared helpers for the poker tests: instant bots, engine positions, a
// fake command sink and a table harness that draws a hand-made model.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Card;
import 'package:poker_engine/poker_engine.dart';
import 'package:twentynine/src/app.dart';
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/poker/poker_controller.dart';
import 'package:twentynine/src/poker/poker_routes.dart';
import 'package:twentynine/src/poker/poker_saved_match.dart';
import 'package:twentynine/src/poker/poker_store.dart';
import 'package:twentynine/src/poker/poker_table_source.dart';
import 'package:twentynine/src/poker/ui/poker_table_screen.dart';
import 'package:twentynine/src/ui/theme.dart';

import '../test_helpers.dart';

/// Bots act at once and inline. Hard is played by the Easy bot so whole
/// matches stay fast (the Hard mapping is tested on its own).
Future<PokerAction> fastPokerThinker(PokerState s, PokerBot bot) async =>
    pokerBotAction(s, bot is HardPokerBot ? const EasyPokerBot() : bot);

List<Override> pokerOverrides(
  PokerStore store, {
  PokerBotThinker thinker = fastPokerThinker,
  int? seed = 7,
}) => [
  pokerStoreProvider.overrideWithValue(store),
  pokerBotThinkerProvider.overrideWithValue(thinker),
  pokerBotDelayProvider.overrideWithValue((_) => Duration.zero),
  pokerWatchResultHoldProvider.overrideWithValue(Duration.zero),
  pokerMatchSeedProvider.overrideWithValue(seed),
];

/// The whole app with instant poker bots.
Widget pokerApp(PokerStore store, {PokerBotThinker? thinker}) => ProviderScope(
  overrides: [
    ...testOverrides(MemoryLocalStore()),
    ...pokerOverrides(store, thinker: thinker ?? fastPokerThinker),
  ],
  child: const TwentyNineApp(),
);

/// Applies [move] for whoever is on turn.
PokerState applyPoker(PokerState s, PokerMove move) => (PokerEngine.apply(
  s,
  PokerAction(seat: s.turn!, move: move),
) as PokerAccepted).state;

/// Plays bots (every seat) until [done] or the match ends.
PokerState playPokerUntil(
  PokerState s,
  bool Function(PokerState) done, {
  PokerBot bot = const EasyPokerBot(),
  int limit = 20000,
}) {
  for (var i = 0; i < limit; i++) {
    if (done(s) || s.phase == PokerPhase.matchEnd) return s;
    s = applyPoker(s, pokerBotAction(s, bot).move);
  }
  fail('position never reached');
}

PokerState newPokerMatch(int seats, {int seed = 3}) => PokerEngine.newMatch(
  matchSeed: seed,
  config: PokerConfig(seats: seats),
);

/// A preflop position where [me] must act after everyone before has
/// called (several bet chips on the table).
PokerState facingCalls(int seats, {int me = 0, int seed = 3}) {
  var s = newPokerMatch(seats, seed: seed);
  for (var hand = 0; hand < 40; hand++) {
    // Everyone calls until it is my turn in this hand.
    while (s.turn != me && s.phase == PokerPhase.preflop) {
      s = applyPoker(s, pokerBotAction(s, const CallingStationPokerBot()).move);
    }
    final l = PokerEngine.legalActions(s, me);
    if (s.turn == me && s.phase == PokerPhase.preflop && l.canCall) return s;
    s = playPokerUntil(s, (x) => x.handNumber > s.handNumber);
  }
  fail('no position facing calls');
}

/// Long-ish names for layout tests ("You" at [me]).
List<String> longNames(int seats, {int me = 0}) {
  const pool = [
    'Priyanka',
    'Alexandra',
    'Siddharth',
    'Gabriella',
    'Maximilian',
    'Anastasia',
    'Bartholomew',
    'Rajeshwari',
    'Christopher',
  ];
  var k = 0;
  return [for (var s = 0; s < seats; s++) s == me ? 'You' : pool[k++]];
}

/// A model as the offline source builds it, for seat [me] of [s].
PokerTableModel modelOf(
  PokerState s, {
  int me = 0,
  List<String>? names,
  List<PokerHandResult> pending = const [],
  List<PokerCard> resultHoleCards = const [],
  bool watching = false,
  bool busy = false,
  String? error,
}) {
  final view = PokerEngine.viewFor(s, me);
  return PokerTableModel(
    view: view,
    names: names ?? longNames(s.config.seats, me: me),
    legal: pending.isEmpty && !busy && error == null
        ? view.legal
        : PokerLegalActions.none,
    pendingResults: pending,
    resultHoleCards: resultHoleCards,
    busy: busy,
    error: error,
    subtitle: 'Easy bots',
    watching: watching,
  );
}

/// Records what the table asked for. [continueAfterResult] drops the first
/// pending result from [holder] (so several results can be stepped through).
class FakePokerCommands implements PokerCommands {
  FakePokerCommands([this.holder]);

  final ModelHolder? holder;
  final moves = <PokerMove>[];
  int continues = 0;
  int retries = 0;
  int watches = 0;
  int newMatches = 0;
  final leaves = <bool>[];
  String? refuseWith;

  @override
  Future<String?> act(PokerMove move) async {
    moves.add(move);
    return refuseWith;
  }

  @override
  Future<void> continueAfterResult() async {
    continues++;
    final h = holder;
    if (h == null) return;
    final m = h.state;
    h.set(
      PokerTableModel(
        view: m.view!,
        names: m.names,
        pendingResults: m.pendingResults.skip(1).toList(),
        subtitle: m.subtitle,
      ),
    );
  }

  @override
  Future<void> retry() async => retries++;

  @override
  Future<void> watch() async => watches++;

  @override
  Future<void> newMatch() async => newMatches++;

  @override
  void leave(BuildContext context, {bool home = false}) => leaves.add(home);
}

class ModelHolder extends Notifier<PokerTableModel> {
  ModelHolder(this._initial);
  final PokerTableModel _initial;

  @override
  PokerTableModel build() => _initial;

  void set(PokerTableModel m) => state = m;
}

/// Draws [model] on the poker table screen at [size] (no router).
Future<FakePokerCommands> pumpTable(
  WidgetTester tester,
  PokerTableModel model, {
  Size size = const Size(360, 640),
}) async {
  setScreen(tester, size);
  final holderProvider = NotifierProvider<ModelHolder, PokerTableModel>(
    () => ModelHolder(model),
  );
  FakePokerCommands? commands;
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        pokerTableModelProvider.overrideWith(
          (ref) => ref.watch(holderProvider),
        ),
        pokerCommandsProvider.overrideWith((ref) {
          return commands = FakePokerCommands(
            ref.read(holderProvider.notifier),
          );
        }),
      ],
      child: MaterialApp(theme: Royal.theme(), home: const PokerTableScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return commands!;
}

/// A saved match for [s] with you at seat 0.
PokerSavedMatch savedPoker(
  PokerState s, {
  PokerDifficulty difficulty = PokerDifficulty.easy,
  int acknowledgedHand = 0,
}) => PokerSavedMatch(
  state: s,
  difficulty: difficulty,
  humanSeat: 0,
  names: pokerSeatNames(s.config.seats, 0, 1),
  matchId: 1,
  acknowledgedHand: acknowledgedHand,
);

/// A result finished by one bot action (so `recentHandResults` holds it):
/// plays bots until a hand with a showdown ends (or any hand when
/// [showdown] is false).
PokerState stateWithFreshResult(
  int seats, {
  bool showdown = true,
  int seed = 11,
}) => playPokerUntil(
  newPokerMatch(seats, seed: seed),
  (s) =>
      s.recentHandResults.isNotEmpty &&
      (!showdown || !s.recentHandResults.last.endedByFold) &&
      s.phase != PokerPhase.matchEnd,
);
