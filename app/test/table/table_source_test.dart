// The table "match source" contract (lib/src/table/): the table draws only
// from a TableModel and acts only through MatchCommands, so an online
// client that has nothing but a SeatView and the server's legal list can
// drive the very same screen.
import 'dart:async';
import 'dart:convert';

import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/game/providers.dart';
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/persistence/saved_match.dart';
import 'package:twentynine/src/table/table_source.dart';
import 'package:twentynine/src/ui/playing_card.dart';
import 'package:twentynine/src/ui/table_screen.dart';
import 'package:twentynine/src/ui/theme.dart';

import '../test_helpers.dart';
import '../ui_states.dart';

const _s = Seats.south;

/// Bots that never move, so an offline table stays exactly where it is.
Future<GameAction> _frozen(MatchState s, Bot bot) =>
    Completer<GameAction>().future;

/// What a client receives: the view and the legal list, through JSON.
SeatView _wireView(MatchState s) => SeatView.fromJson(
  (jsonDecode(jsonEncode(Engine.viewFor(s, _s).toJson())) as Map)
      .cast<String, Object?>(),
);

List<Move> _wireLegal(List<Move> legal) => [
  for (final m in legal)
    Move.fromJson(
      (jsonDecode(jsonEncode(m.toJson())) as Map).cast<String, Object?>(),
    ),
];

/// A model built only from a wire view and a wire legal list (no state).
TableModel _fakeModel(
  SeatView view,
  List<Move> legal, {
  bool awaitingHandAck = false,
  bool collecting = false,
  bool canSkip = false,
  bool busy = false,
  String? error,
  SeatLabels? labels,
  OnlineExtras? online,
}) => TableModel(
  view: view,
  legal: legal,
  awaitingHandAck: awaitingHandAck,
  collecting: collecting,
  canSkip: canSkip,
  busy: busy,
  error: error,
  subtitle: 'Easy bots',
  handResultRevealForced: view.lastHandResult?.revealForced ?? false,
  labels: labels,
  online: online,
);

/// The model a client would build for [s] (as the "server" sends it).
TableModel _modelFor(MatchState s, {int acknowledgedHand = 0}) {
  final r = s.lastHandResult;
  final awaiting = r != null && r.handNumber > acknowledgedHand;
  final legal = s.turn == _s && !awaiting
      ? _wireLegal(Engine.legalActions(s, _s))
      : const <Move>[];
  return _fakeModel(_wireView(s), legal, awaitingHandAck: awaiting);
}

class _Calls implements MatchCommands {
  final log = <String>[];
  String? refuse;

  @override
  Future<String?> play(Move move) async {
    log.add('play ${jsonEncode(move.toJson())}');
    return refuse;
  }

  @override
  Future<void> acknowledgeHand() async => log.add('ack');

  @override
  Future<void> skip() async => log.add('skip');

  @override
  Future<void> retry() async => log.add('retry');

  @override
  void clearError() => log.add('clearError');

  @override
  Future<void> playAgain() async => log.add('playAgain');

  @override
  void leave(BuildContext context) => log.add('leave');
}

class _ModelHolder extends Notifier<TableModel> {
  _ModelHolder(this._initial);
  final TableModel _initial;

  @override
  TableModel build() => _initial;

  void set(TableModel m) => state = m;
}

Widget _harness({required List<Override> overrides, Widget? child}) =>
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        theme: Royal.theme(),
        home: child ?? const TableScreen(),
      ),
    );

/// The table route as an online client would mount it: the app's root scope
/// plus a nested scope that swaps in the route's source.
Widget _fakeTable(
  TableModel model,
  MatchCommands commands, {
  NotifierProvider<_ModelHolder, TableModel>? holder,
}) => _harness(
  overrides: testOverrides(MemoryLocalStore(), thinker: _frozen),
  child: ProviderScope(
    overrides: [
      if (holder == null)
        tableModelProvider.overrideWithValue(model)
      else
        tableModelProvider.overrideWith((ref) => ref.watch(holder)),
      matchCommandsProvider.overrideWithValue(commands),
    ],
    child: const TableScreen(),
  ),
);

Widget _offlineTable(
  MatchState s, {
  int acknowledgedHand = 0,
  Duration trickPause = Duration.zero,
}) => _harness(
  overrides: testOverrides(
    MemoryLocalStore(),
    initial: saved(s, acknowledgedHand: acknowledgedHand),
    thinker: _frozen,
    trickPause: trickPause,
  ),
);

/// The table's render tree: every render object with its size, position,
/// text, decoration and opacity (not its creator chain, which names the
/// provider scopes).
String _dump(WidgetTester tester) {
  final out = StringBuffer();
  void visit(RenderObject r, int depth) {
    out
      ..write('  ' * depth)
      ..write(r.runtimeType);
    if (r is RenderBox && r.hasSize) {
      out.write(' ${r.size} @ ${r.localToGlobal(Offset.zero)}');
    }
    if (r is RenderParagraph) out.write(' "${r.text.toPlainText()}"');
    if (r is RenderDecoratedBox) out.write(' ${r.decoration}');
    if (r is RenderOpacity) out.write(' opacity ${r.opacity}');
    if (r is RenderAnimatedOpacity) out.write(' opacity ${r.opacity.value}');
    if (r is RenderTransform) out.write(' transformed');
    out.writeln();
    r.visitChildren((c) => visit(c, depth + 1));
  }

  visit(tester.renderObject(find.byType(TableScreen)), 0);
  return out.toString();
}

MatchState _finishedMatch() {
  var s = Engine.newMatch(matchSeed: 29, firstDealer: Seats.west);
  for (var i = 0; i < 20000 && s.phase != Phase.matchEnd; i++) {
    s = step(s);
  }
  return s;
}

MatchState _allPassed() {
  var s = Engine.newMatch(matchSeed: 4, firstDealer: Seats.west);
  for (final seat in [Seats.south, Seats.east, Seats.north, Seats.west]) {
    s = apply(s, seat, const PassMove());
  }
  return s;
}

/// South plays the 4th card of a trick next.
MatchState _southCompletes() => find2(
  (seed) => playUntil(
    eastBidsPlay(seed, TrumpChoice.hearts),
    (s) => s.turn == _s && s.currentTrick.length == 3,
  ),
);

/// Play under way with East or West (an opponent) on turn.
MatchState _opponentOnTurn() {
  var s = eastBidsPlay(4, TrumpChoice.hearts);
  while (s.turn != Seats.east && s.turn != Seats.west) {
    s = stepNoReveal(s);
  }
  return s;
}

void main() {
  final finished = _finishedMatch();
  final cases = <String, (MatchState, int)>{
    'auction': (southAuction(), 0),
    'trump picker': (southPicking(), 0),
    'double prompt': (eastBidsUntilSouthDoubles(4, TrumpChoice.hearts), 0),
    'bot on turn': (_opponentOnTurn(), 0),
    'reveal button': (southCanCall(), 0),
    'forced 7th card': (southForcedSeventh(), 0),
    'hand result': (_allPassed(), 0),
    'match result': (finished, finished.lastHandResult!.handNumber),
  };

  for (final size in [portrait, const Size(740, 360)]) {
    for (final MapEntry(key: name, value: (state, ack)) in cases.entries) {
      testWidgets('a wire-only model draws the same table: $name, '
          '${size.width.toInt()}x${size.height.toInt()}', (tester) async {
        setScreen(tester, size);
        await tester.pumpWidget(_offlineTable(state, acknowledgedHand: ack));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        final offline = _dump(tester);

        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          _fakeTable(_modelFor(state, acknowledgedHand: ack), _Calls()),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(_dump(tester), offline);
      });
    }
  }

  testWidgets('a trick collection from views draws the same table', (
    tester,
  ) async {
    setScreen(tester, portrait);
    final before = _southCompletes();
    final move = Engine.legalActions(
      before,
      _s,
    ).whereType<PlayCardMove>().first;
    final after = apply(before, _s, move);

    // Offline: the human plays the 4th card; the controller collects it.
    await tester.pumpWidget(
      _offlineTable(before, trickPause: trickCollectionDuration),
    );
    await tester.pump();
    final c = containerOf(tester);
    unawaited(c.read(matchCommandsProvider).play(move));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final offline = _dump(tester);
    await tester.pump(trickCollectionDuration);

    // Online: the same, built from the two views and the played card.
    await tester.pumpWidget(const SizedBox());
    final holder = NotifierProvider<_ModelHolder, TableModel>(
      () => _ModelHolder(_modelFor(before)),
    );
    await tester.pumpWidget(
      _fakeTable(_modelFor(before), _Calls(), holder: holder),
    );
    await tester.pump();
    ProviderScope.containerOf(tester.element(find.byType(TableScreen)))
        .read(holder.notifier)
        .set(
          _fakeModel(
            SeatView.presentCompletedTrick(
              _wireView(before),
              _wireView(after),
              PlayedCard(_s, move.card),
            ),
            const [],
            collecting: true,
          ),
        );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(_dump(tester), offline);
  });

  group('commands go to the route source', () {
    testWidgets('playing a card, Skip and Home', (tester) async {
      setScreen(tester, portrait);
      final s = southCanCall();
      final calls = _Calls();
      final model = _fakeModel(
        _wireView(s),
        _wireLegal(Engine.legalActions(s, _s)),
        canSkip: true,
      );
      await tester.pumpWidget(_fakeTable(model, calls));
      await tester.pump();

      final card = model.legal.whereType<PlayCardMove>().first.card;
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is PlayingCard && w.card == card && w.onTap != null,
        ),
      );
      await tester.pump();
      expect(calls.log, ['play ${jsonEncode(PlayCardMove(card).toJson())}']);

      calls.log.clear();
      await tester.tap(find.text('Skip'));
      await tester.tap(find.byTooltip('Home'));
      await tester.pump();
      expect(calls.log, ['skip', 'leave']);
    });

    testWidgets('a refused move shows the reason', (tester) async {
      setScreen(tester, portrait);
      final s = southAuction();
      final calls = _Calls()..refuse = 'It is not your turn.';
      await tester.pumpWidget(_fakeTable(_modelFor(s), calls));
      await tester.pump();
      await tester.tap(find.text('Pass'));
      await tester.pump();
      expect(calls.log, ['play {"type":"pass"}']);
      expect(find.text('It is not your turn.'), findsOneWidget);
    });

    testWidgets('Retry, Continue, Play again', (tester) async {
      setScreen(tester, portrait);
      final calls = _Calls();
      final holder = NotifierProvider<_ModelHolder, TableModel>(
        () => _ModelHolder(
          _fakeModel(
            _wireView(_allPassed()),
            const [],
            awaitingHandAck: true,
            error: 'Could not save. Please try again.',
          ),
        ),
      );
      await tester.pumpWidget(
        _fakeTable(_modelFor(_allPassed()), calls, holder: holder),
      );
      await tester.pump();
      await tester.tap(find.text('Retry'));
      await tester.tap(find.text('Continue'));
      await tester.pump();
      expect(calls.log, ['retry', 'ack']);

      ProviderScope.containerOf(tester.element(find.byType(TableScreen)))
          .read(holder.notifier)
          .set(
            _modelFor(
              finished,
              acknowledgedHand: finished.lastHandResult!.handNumber,
            ),
          );
      await tester.pump();
      calls.log.clear();
      await tester.tap(find.text('Play again'));
      await tester.tap(find.text('Home'));
      await tester.pump();
      expect(calls.log, ['playAgain', 'leave']);
    });

    testWidgets('busy disables input', (tester) async {
      setScreen(tester, portrait);
      final s = southAuction();
      final calls = _Calls();
      final m = _modelFor(s);
      await tester.pumpWidget(
        _fakeTable(_fakeModel(m.view!, m.legal, busy: true), calls),
      );
      await tester.pump();
      await tester.tap(find.text('Pass'), warnIfMissed: false);
      await tester.pump();
      expect(calls.log, isEmpty);
    });

    testWidgets('no view: only the error and Home', (tester) async {
      setScreen(tester, portrait);
      final calls = _Calls();
      await tester.pumpWidget(
        _fakeTable(const TableModel.none(error: 'Room closed.'), calls),
      );
      await tester.pump();
      expect(find.text('Room closed.'), findsOneWidget);
      await tester.tap(find.text('Home'));
      await tester.tap(find.text('Retry'));
      expect(calls.log, ['leave', 'retry']);
    });
  });

  group('online extras', () {
    final s = _opponentOnTurn();

    TableModel online({OnlineExtras? extras, SeatLabels? labels}) =>
        _fakeModel(_wireView(s), const [], labels: labels, online: extras);

    testWidgets('are hidden offline', (tester) async {
      setScreen(tester, portrait);
      await tester.pumpWidget(_fakeTable(online(), _Calls()));
      await tester.pump();
      expect(find.byKey(const ValueKey('connection-dot')), findsNothing);
      expect(find.byKey(const ValueKey('turn-ring')), findsNothing);
      for (var seat = 0; seat < 4; seat++) {
        expect(find.byKey(ValueKey('plate-caption-$seat')), findsNothing);
      }
      expect(find.text('Partner'), findsWidgets); // the offline name
    });

    for (final size in [portrait, const Size(740, 336), const Size(360, 640)]) {
      testWidgets('names, roles, takeover, dots and the turn ring show '
          'online, ${size.width.toInt()}x${size.height.toInt()}', (
        tester,
      ) async {
        setScreen(tester, size);
        final model = online(
          labels: const SeatLabels(_s, names: ['Me', 'Priya', 'Rahul', 'Amit']),
          extras: OnlineExtras(
            connection: ConnectionStatus.reconnecting,
            seats: const [
              OnlineSeat(),
              OnlineSeat(),
              OnlineSeat(connected: false, botControlled: true),
              OnlineSeat(),
            ],
            turnDeadline: DateTime.now().add(const Duration(seconds: 20)),
            turnLimit: const Duration(seconds: 30),
          ),
        );
        await tester.pumpWidget(_fakeTable(model, _Calls()));
        await tester.pump();
        expect(tester.takeException(), isNull);
        final w = Seats.west, n = Seats.north, e = Seats.east;
        final names = model.labels;
        expect(find.text(names.name(e)), findsOneWidget);
        expect(find.text(names.name(w)), findsOneWidget);
        expect(find.text(names.name(n)), findsOneWidget);
        // The partner's real name with its role; the bot seat's takeover.
        final partner = Seats.partner(_s);
        expect(find.byKey(ValueKey('plate-caption-$partner')), findsOneWidget);
        expect(find.text('Bot · for ${names.name(2)}'), findsOneWidget);
        expect(find.byKey(const ValueKey('connection-dot')), findsOneWidget);
        expect(
          find.bySemanticsLabel(ConnectionStatus.reconnecting.label),
          findsOneWidget,
        );
        // The on-turn seat is connected and not bot-run: it has the ring.
        final turn = model.view!.turn!;
        expect(
          find.descendant(
            of: find.byKey(ValueKey('plate-$turn')),
            matching: find.byKey(const ValueKey('turn-ring')),
          ),
          findsOneWidget,
        );
      });
    }
  });

  test('SeatLabels: offline names by default, real names online', () {
    const off = SeatLabels(_s);
    expect(off.name(_s), 'You');
    expect(off.name(Seats.partner(_s)), 'Partner');
    expect(off.role(Seats.east), isNull);
    const on = SeatLabels(_s, names: ['Me', 'Priya', null, '']);
    expect(on.name(_s), 'You');
    expect(on.name(1), 'Priya');
    expect(on.name(2), off.name(2)); // missing name: the offline name
    expect(on.name(3), off.name(3));
    expect(on.role(Seats.partner(_s)), 'Partner');
    expect(on.role(Seats.east), 'Opp.');
    expect(on.role(_s), isNull);
  });

  test('offline model: legal moves only on my turn, from the saved match', () {
    final s = southAuction();
    final model = ProviderContainer(
      overrides: testOverrides(MemoryLocalStore(), initial: saved(s)),
    );
    addTearDown(model.dispose);
    final m = model.read(tableModelProvider);
    expect(m.subtitle, '${Difficulty.easy.label} bots');
    expect(
      [for (final mv in m.legal) jsonEncode(mv.toJson())],
      [for (final mv in Engine.legalActions(s, _s)) jsonEncode(mv.toJson())],
    );
    expect(m.view!.toJson(), Engine.viewFor(s, _s).toJson());
  });
}
