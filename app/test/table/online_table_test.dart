// The online table (A4 / app.md §2.4, §3): OnlineRoomState -> TableModel,
// MatchCommands -> OnlineRoomController, the collect hold, the banners, the
// turn ring and real names. A fake controller stands in for the room: no
// socket, no server.
import 'dart:convert';

import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/online/room_socket.dart' as net;
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/table/online_table_source.dart';
import 'package:twentynine/src/table/table_source.dart';
import 'package:twentynine/src/ui/playing_card.dart';
import 'package:twentynine/src/ui/suit_text.dart';
import 'package:twentynine/src/ui/table_screen.dart';
import 'package:twentynine/src/ui/table_text.dart';
import 'package:twentynine/src/ui/theme.dart';

import '../test_helpers.dart';
import '../ui_states.dart';

const _s = Seats.south;

// ------------------------------------------------------------------ fakes

class FakeRoom extends OnlineRoomController {
  FakeRoom(this._initial);
  final OnlineRoomState _initial;
  final calls = <String>[];
  String? playResult;
  String? reclaimResult;

  @override
  OnlineRoomState build() => _initial;

  void emit(OnlineRoomState s) => state = s;

  @override
  Future<String?> play(Move move) async {
    calls.add('play ${jsonEncode(move.toJson())}');
    return playResult;
  }

  @override
  void ackHand() {
    calls.add('ackHand');
    state = state.copyWith(handToAck: () => null);
  }

  @override
  void skipVote(bool accept) => calls.add('skipVote $accept');

  @override
  void retry() => calls.add('retry');

  @override
  void clearError() => calls.add('clearError');

  @override
  void clearNotice() => calls.add('clearNotice');

  @override
  Future<String?> rematch() async {
    calls.add('rematch');
    return null;
  }

  @override
  Future<String?> reclaimSeat() async {
    calls.add('reclaimSeat');
    return reclaimResult;
  }

  @override
  Future<String?> leave() async {
    calls.add('leave');
    state = OnlineRoomState(connection: state.connection);
    return null;
  }

  @override
  void setCollecting(bool value) {
    if (state.collecting == value) return;
    calls.add('setCollecting $value');
    state = state.copyWith(collecting: value);
  }
}

// ------------------------------------------------------------------ states

/// Long names, with a bot in the West seat.
const _longWithBot = <String?>[
  'Soumyadip Mandal',
  'Priyanka Chatterjee',
  'Bartholomew Fitzgerald',
  null,
];

const shortNames = ['Soumya', 'Priya', 'Rahul', null];
const longNames = [
  'Soumyadip Mandal',
  'Priyanka Chatterjee',
  'Bartholomew Fitzgerald',
  'Venkataraghavan Subramanian',
];

RoomSeat _seat(
  int i,
  String? name, {
  bool botControlled = false,
  bool connected = true,
}) => name == null
    ? RoomSeat(
        seat: i,
        kind: SeatKind.bot,
        name: 'Bot',
        ready: true,
        connected: true,
        botControlled: true,
        away: false,
        leftMatch: false,
      )
    : RoomSeat(
        seat: i,
        kind: SeatKind.human,
        playerId: 'p$i',
        name: name,
        ready: true,
        connected: connected,
        botControlled: botControlled,
        away: false,
        leftMatch: false,
      );

RoomSnapshot _room({
  List<String?> names = shortNames,
  Set<int> botControlled = const {},
  Set<int> disconnected = const {},
}) => RoomSnapshot(
  roomId: 'r1',
  code: '482913',
  status: RoomStatus.playing,
  hostPlayerId: 'p0',
  botDifficulty: BotDifficulty.easy,
  youPlayerId: 'p0',
  youSeat: _s,
  seats: [
    for (var i = 0; i < 4; i++)
      _seat(
        i,
        names[i],
        botControlled: botControlled.contains(i),
        connected: !disconnected.contains(i),
      ),
  ],
  teamWins: const [0, 0],
  matchNo: 1,
);

final _now = DateTime.now().millisecondsSinceEpoch;

OnlineMatch _match(
  MatchState s, {
  SeatView? previous,
  List<RoomEvent> events = const [],
  int? turnDeadline,
  int? pauseUntil,
  bool canSkip = false,
}) => OnlineMatch(
  roomId: 'r1',
  matchNo: 1,
  stateVersion: s.stateVersion,
  view: Engine.viewFor(s, _s),
  legal: s.turn == _s ? Engine.legalActions(s, _s) : const [],
  turnSeat: s.turn,
  turnDeadline: turnDeadline,
  pauseUntil: pauseUntil,
  serverNow: _now,
  canSkip: canSkip,
  skip: null,
  seats: const [],
  events: events,
  previousView: previous,
);

OnlineRoomState _state(
  MatchState s, {
  List<String?> names = shortNames,
  Set<int> botControlled = const {},
  Set<int> disconnected = const {},
  net.ConnectionStatus connection = net.ConnectionStatus.online,
  Duration? rtt,
  int clockOffsetMs = 0,
  OnlineMatch? match,
  bool collecting = false,
  int? handToAck,
  String? error,
  String? notice,
  PendingAction? pending,
}) => OnlineRoomState(
  connection: connection,
  rtt: rtt,
  clockOffsetMs: clockOffsetMs,
  room: _room(
    names: names,
    botControlled: botControlled,
    disconnected: disconnected,
  ),
  match: match ?? _match(s),
  collecting: collecting,
  handToAck: handToAck,
  error: error,
  notice: notice,
  pending: pending,
);

/// South plays the 4th card of a trick next.
MatchState _southCompletes() => find2(
  (seed) => playUntil(
    eastBidsPlay(seed, TrumpChoice.hearts),
    (s) => s.turn == _s && s.currentTrick.length == 3,
  ),
);

/// The state after South's 4th card, as the server sends it: the view
/// one version earlier and the hand's events.
OnlineMatch _completedTrick() {
  final before = _southCompletes();
  final card = Engine.legalActions(
    before,
    _s,
  ).whereType<PlayCardMove>().first.card;
  final after = apply(before, _s, PlayCardMove(card));
  return _match(
    after,
    previous: Engine.viewFor(before, _s),
    events: [
      RoomEvent(after.stateVersion, RoomEventKind.cardPlayed, {
        'seat': _s,
        'card': card.code,
      }),
      RoomEvent(after.stateVersion, RoomEventKind.trickWon, {
        'seat': after.completedTricks.last.winner,
      }),
    ],
  );
}

/// Play under way with East (a human opponent) on turn.
MatchState _eastOnTurn() => find2(
  (seed) => playUntil(
    eastBidsPlay(seed, TrumpChoice.hearts),
    (s) => s.turn == Seats.east,
  ),
);

/// Play under way with South on turn, a trick already won.
MatchState _southOnTurnAfterATrick() => find2(
  (seed) => playUntil(
    eastBidsPlay(seed, TrumpChoice.hearts),
    (s) =>
        s.turn == _s &&
        s.completedTricks.isNotEmpty &&
        !Engine.legalActions(s, _s).contains(const CallRevealMove()) &&
        !Engine.legalActions(s, _s).contains(const ClaimPairMove()),
  ),
);

/// East bid 16 (South passed); North is bidding.
MatchState _eastHighBid() {
  var s = Engine.newMatch(matchSeed: 4, firstDealer: Seats.west);
  s = apply(s, _s, const PassMove());
  return apply(s, Seats.east, const BidMove(16));
}

/// The first hand (East bid) has just ended.
MatchState _handOver() {
  var s = eastBidsPlay(4, TrumpChoice.hearts);
  while (s.handNumber == 1) {
    s = stepNoReveal(s);
  }
  return s;
}

MatchState _finishedMatch() {
  var s = Engine.newMatch(matchSeed: 29, firstDealer: Seats.west);
  for (var i = 0; i < 20000 && s.phase != Phase.matchEnd; i++) {
    s = step(s);
  }
  return s;
}

// ----------------------------------------------------------------- harness

final _store = MemoryLocalStore();

Widget _table(FakeRoom room, {bool showTable = true}) => ProviderScope(
  overrides: [
    ...testOverrides(_store),
    onlineRoomProvider.overrideWith(() => room),
  ],
  child: MaterialApp(
    theme: Royal.theme(),
    home: showTable
        ? const OnlineTableScope(child: TableScreen())
        : const Scaffold(body: Text('Lobby')),
  ),
);

Widget _routedTable(FakeRoom room) => ProviderScope(
  overrides: [
    ...testOverrides(MemoryLocalStore()),
    onlineRoomProvider.overrideWith(() => room),
  ],
  child: MaterialApp.router(
    theme: Royal.theme(),
    routerConfig: GoRouter(
      initialLocation: '/room/482913/table',
      routes: [
        GoRoute(
          path: '/room/:code/table',
          builder: (_, _) => const OnlineTableScope(child: TableScreen()),
        ),
        GoRoute(
          path: '/friends',
          builder: (_, _) => const Scaffold(body: Text('Friends hub')),
        ),
      ],
    ),
  ),
);

Future<FakeRoom> _open(WidgetTester tester, OnlineRoomState s) async {
  final room = FakeRoom(s);
  await tester.pumpWidget(_table(room));
  await tester.pump();
  return room;
}

Finder get _playableCard =>
    find.byWidgetPredicate((w) => w is PlayingCard && w.onTap != null);

double? _ringValue(WidgetTester tester) => tester
    .widget<CircularProgressIndicator>(find.byKey(const ValueKey('turn-ring')))
    .value;

Color? _ringColor(WidgetTester tester) => tester
    .widget<CircularProgressIndicator>(find.byKey(const ValueKey('turn-ring')))
    .color;

void main() {
  group('model mapping', () {
    test('no room or match: nothing to draw', () {
      expect(onlineTableModel(const OnlineRoomState()).view, isNull);
      expect(
        onlineTableModel(const OnlineRoomState(error: 'Room closed.')).error,
        'Room closed.',
      );
    });

    test('view, legal, labels, subtitle, seats and the clock', () {
      final s = _southOnTurnAfterATrick();
      final m = onlineTableModel(
        _state(
          s,
          botControlled: {Seats.north},
          disconnected: {Seats.north},
          clockOffsetMs: 250,
          match: _match(s, turnDeadline: _now + 20000, canSkip: true),
        ),
      );
      expect(m.view!.toJson(), Engine.viewFor(s, _s).toJson());
      expect(
        [for (final mv in m.legal) jsonEncode(mv.toJson())],
        [for (final mv in Engine.legalActions(s, _s)) jsonEncode(mv.toJson())],
      );
      expect(m.subtitle, 'Room 482 913');
      expect(m.labels.mySeat, _s);
      expect(m.labels.name(_s), 'You');
      expect(m.labels.name(Seats.east), 'Priya');
      expect(m.labels.name(Seats.north), 'Rahul');
      expect(m.labels.name(Seats.west), 'West bot');
      expect(m.busy, isFalse);
      expect(m.canSkip, isTrue);
      expect(m.collecting, isFalse);
      expect(m.awaitingHandAck, isFalse);
      final online = m.online!;
      expect(online.connection, ConnectionStatus.online);
      expect(online.seat(Seats.north).botControlled, isTrue);
      expect(online.seat(Seats.north).connected, isFalse);
      expect(online.seat(Seats.west).botControlled, isFalse); // a bot seat
      expect(online.seat(Seats.west).connected, isTrue);
      expect(
        online.turnDeadline,
        DateTime.fromMillisecondsSinceEpoch(_now + 20000 - 250),
      );
      expect(online.turnLimit, const Duration(seconds: 30));
    });

    test('connection: slow, reconnecting and offline lock input', () {
      final s = _southOnTurnAfterATrick();
      ConnectionStatus dot(net.ConnectionStatus c, [Duration? rtt]) =>
          onlineTableModel(_state(s, connection: c, rtt: rtt))
              .online!
              .connection;
      expect(
        dot(net.ConnectionStatus.online, const Duration(milliseconds: 120)),
        ConnectionStatus.online,
      );
      expect(
        dot(net.ConnectionStatus.online, const Duration(milliseconds: 450)),
        ConnectionStatus.slow,
      );
      expect(
        dot(net.ConnectionStatus.reconnecting),
        ConnectionStatus.reconnecting,
      );
      expect(
        dot(net.ConnectionStatus.connecting),
        ConnectionStatus.reconnecting,
      );
      expect(dot(net.ConnectionStatus.stopped), ConnectionStatus.offline);
      final m = onlineTableModel(
        _state(s, connection: net.ConnectionStatus.reconnecting),
      );
      expect(m.legal, isEmpty);
      expect(m.busy, isTrue);
    });

    test('pending move, bot takeover and notices', () {
      final s = _southOnTurnAfterATrick();
      final card = Engine.legalActions(s, _s).whereType<PlayCardMove>().first;
      final pending = onlineTableModel(
        _state(
          s,
          pending: PendingAction(
            actionId: 'a',
            expectedVersion: s.stateVersion,
            move: card,
          ),
        ),
      );
      expect(pending.legal, isEmpty);
      expect(pending.busy, isTrue);
      final bot = onlineTableModel(_state(s, botControlled: {_s}));
      expect(bot.legal, isEmpty);
      expect(bot.busy, isTrue);
      expect(bot.online!.seat(_s).botControlled, isTrue);
      expect(
        onlineTableModel(_state(s, notice: 'The table changed.')).error,
        'The table changed.',
      );
      expect(
        onlineTableModel(_state(s, error: 'Update.', notice: 'x')).error,
        'Update.',
      );
    });

    test('hand result: shown during the hand-end pause until acked', () {
      final s = _handOver();
      final paused = _match(s, pauseUntil: _now + 15000);
      final m = onlineTableModel(_state(s, match: paused, handToAck: 1));
      expect(m.awaitingHandAck, isTrue);
      expect(m.legal, isEmpty);
      expect(m.online!.turnDeadline, isNull);
      expect(m.handResultRevealForced, s.lastHandResult!.revealForced);
      // Acked, or the pause ended (the next hand started): no panel.
      expect(
        onlineTableModel(_state(s, match: paused)).awaitingHandAck,
        isFalse,
      );
      expect(
        onlineTableModel(_state(s, match: _match(s), handToAck: 1))
            .awaitingHandAck,
        isFalse,
      );
    });

    test('collecting: the finished trick stays up (presentation view)', () {
      final done = _completedTrick();
      final m = onlineTableModel(
        _state(_southCompletes(), match: done, collecting: true),
      );
      expect(m.collecting, isTrue);
      expect(m.legal, isEmpty);
      expect(m.view!.currentTrick, isEmpty);
      expect(m.view!.completedTricks.last.cards, hasLength(4));
      expect(m.view!.turn, done.view.turn);
      // Rebuilding the model (a pong, a room update) keeps the very same
      // trick, so the collect animation is not restarted.
      final again = onlineTableModel(
        _state(
          _southCompletes(),
          match: done,
          collecting: true,
          rtt: Duration.zero,
        ),
      );
      expect(
        identical(
          again.view!.completedTricks.last,
          m.view!.completedTricks.last,
        ),
        isTrue,
      );
      // Not collecting: the authoritative view.
      final after = onlineTableModel(_state(_southCompletes(), match: done));
      expect(after.view, same(done.view));
    });

    test('a hand-ending trick is presented from both views', () {
      final before = find2(
        (seed) => playUntil(
          eastBidsPlay(seed, TrumpChoice.hearts),
          (s) =>
              s.turn == _s &&
              s.currentTrick.length == 3 &&
              s.completedTricks.length == 7,
        ),
      );
      final card = Engine.legalActions(
        before,
        _s,
      ).whereType<PlayCardMove>().first.card;
      final after = apply(before, _s, PlayCardMove(card));
      expect(after.handNumber, before.handNumber + 1);
      final m = _match(
        after,
        previous: Engine.viewFor(before, _s),
        events: [
          RoomEvent(after.stateVersion, RoomEventKind.cardPlayed, {
            'seat': _s,
            'card': card.code,
          }),
          RoomEvent(after.stateVersion, RoomEventKind.trickWon, const {}),
          RoomEvent(after.stateVersion, RoomEventKind.handEnded, const {
            'handNumber': 1,
          }),
        ],
      );
      final shown = presentationView(m);
      expect(
        shown.toJson(),
        Engine.viewFor(
          trickCollectionState(before, after, _s, card),
          _s,
        ).toJson(),
      );
    });
  });

  group('commands', () {
    test('route to the room controller', () async {
      final room = FakeRoom(_state(_southOnTurnAfterATrick()));
      final c = ProviderContainer(
        overrides: [onlineRoomProvider.overrideWith(() => room)],
      );
      addTearDown(c.dispose);
      c.read(onlineRoomProvider);
      final commands = c.read(onlineMatchCommandsProvider);
      room.playResult = 'The table changed. Try again.';
      expect(
        await commands.play(const PassMove()),
        'The table changed. Try again.',
      );
      await commands.acknowledgeHand();
      await commands.skip();
      await commands.retry();
      commands.clearError();
      await commands.playAgain();
      expect(room.calls, [
        'play ${jsonEncode(const PassMove().toJson())}',
        'ackHand',
        'skipVote true',
        'retry',
        'clearError',
        'clearNotice',
        'rematch',
      ]);
    });

    testWidgets('cards, Continue, Skip and Retry reach the room', (
      tester,
    ) async {
      setScreen(tester, portrait);
      final s = _southOnTurnAfterATrick();
      final room = await _open(
        tester,
        _state(s, match: _match(s, canSkip: true), notice: 'Try again.'),
      );
      final card = Engine.legalActions(
        s,
        _s,
      ).whereType<PlayCardMove>().first.card;
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is PlayingCard && w.card == card && w.onTap != null,
        ),
      );
      await tester.tap(find.text('Skip'));
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(room.calls, [
        'play ${jsonEncode(PlayCardMove(card).toJson())}',
        'skipVote true',
        'retry',
      ]);

      room.calls.clear();
      final over = _handOver();
      room.emit(
        _state(
          over,
          match: _match(over, pauseUntil: _now + 15000),
          handToAck: 1,
        ),
      );
      await tester.pump();
      await tester.tap(find.text('Continue'));
      await tester.pump();
      expect(room.calls, ['ackHand']);
      expect(find.text('Continue'), findsNothing);
    });

    testWidgets('Leave confirms during a match, leaves and opens the hub', (
      tester,
    ) async {
      setScreen(tester, portrait);
      final room = FakeRoom(_state(_eastOnTurn()));
      await tester.pumpWidget(_routedTable(room));
      await tester.pump();
      await tester.tap(find.byTooltip('Home'));
      await tester.pumpAndSettle();
      expect(find.text('Leave this game?'), findsOneWidget);
      await tester.tap(find.text('Stay'));
      await tester.pumpAndSettle();
      expect(room.calls, isEmpty);
      expect(find.byType(TableScreen), findsOneWidget);

      await tester.tap(find.byTooltip('Home'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Leave'));
      await tester.pumpAndSettle();
      expect(room.calls, ['leave']);
      expect(find.text('Friends hub'), findsOneWidget);
    });

    testWidgets('after the match: Rematch, and Leave without a prompt', (
      tester,
    ) async {
      setScreen(tester, portrait);
      final room = FakeRoom(_state(_finishedMatch()));
      await tester.pumpWidget(_routedTable(room));
      await tester.pump();
      expect(find.text('Play again'), findsNothing);
      await tester.tap(find.text('Rematch'));
      await tester.pump();
      expect(room.calls, ['rematch']);
      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();
      expect(find.text('Leave this game?'), findsNothing);
      expect(room.calls, ['rematch', 'leave']);
      expect(find.text('Friends hub'), findsOneWidget);
    });
  });

  group('trick collection', () {
    testWidgets('the collect animation releases the hold', (tester) async {
      setScreen(tester, portrait);
      final done = _completedTrick();
      final room = await _open(
        tester,
        _state(_southCompletes(), match: done, collecting: true),
      );
      expect(room.holdAfterTrick, isTrue);
      final trick = done.view.completedTricks.last;
      // The finished trick is on the table, nobody is on turn.
      for (final p in trick.cards) {
        expect(find.byKey(ValueKey(p.card.code)), findsWidgets);
      }
      expect(find.text('Collecting trick…'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 500));
      expect(room.calls, isEmpty);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(room.calls, ['setCollecting false']);
      expect(find.text('Collecting trick…'), findsNothing);
    });

    testWidgets('a hold with no trick to draw is released by the fallback', (
      tester,
    ) async {
      setScreen(tester, portrait);
      final room = await _open(
        tester,
        _state(_eastHighBid(), collecting: true),
      );
      await tester.pump(const Duration(milliseconds: 1000));
      expect(room.calls, isEmpty);
      await tester.pump(OnlineTableScope.collectFallback);
      expect(room.calls, ['setCollecting false']);
    });

    testWidgets('leaving the table ends a hold', (tester) async {
      setScreen(tester, portrait);
      final room = FakeRoom(
        _state(_southCompletes(), match: _completedTrick(), collecting: true),
      );
      await tester.pumpWidget(_table(room));
      await tester.pump();
      // The route goes away; the app (and the room) stay.
      await tester.pumpWidget(_table(room, showTable: false));
      await tester.pump();
      expect(room.holdAfterTrick, isFalse);
      expect(room.calls, ['setCollecting false']);
    });
  });

  group('banners', () {
    testWidgets('Reconnecting… freezes input; Back online after', (
      tester,
    ) async {
      setScreen(tester, portrait);
      final s = _southOnTurnAfterATrick();
      final room = await _open(tester, _state(s));
      expect(_playableCard, findsWidgets);
      expect(find.byKey(const ValueKey('reconnect-banner')), findsNothing);

      room.emit(_state(s, connection: net.ConnectionStatus.reconnecting));
      await tester.pump();
      expect(find.byKey(const ValueKey('reconnect-banner')), findsOneWidget);
      expect(find.text('Reconnecting…'), findsOneWidget);
      expect(_playableCard, findsNothing);
      await tester.tap(find.byType(PlayingCard).last, warnIfMissed: false);
      await tester.pump();
      expect(room.calls, isEmpty);

      room.emit(_state(s));
      await tester.pump();
      expect(find.byKey(const ValueKey('reconnect-banner')), findsNothing);
      expect(find.text('Back online'), findsOneWidget);
      expect(_playableCard, findsWidgets);
      await tester.pump(const Duration(milliseconds: 1600));
      expect(find.text('Back online'), findsNothing);
    });

    testWidgets("my turn timer note; the banner's Leave", (tester) async {
      setScreen(tester, portrait);
      final s = _southOnTurnAfterATrick();
      final room = FakeRoom(
        _state(
          s,
          connection: net.ConnectionStatus.reconnecting,
          match: _match(s, turnDeadline: _now + 20000),
        ),
      );
      await tester.pumpWidget(_routedTable(room));
      await tester.pump();
      expect(find.text('Your turn timer is still running'), findsOneWidget);
      await tester.tap(find.text('Leave'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Leave'));
      await tester.pumpAndSettle();
      expect(room.calls, ['leave']);
    });

    testWidgets("a bot playing for me: I'm back reclaims the seat", (
      tester,
    ) async {
      setScreen(tester, portrait);
      final s = _southOnTurnAfterATrick();
      final room = await _open(tester, _state(s, botControlled: {_s}));
      expect(find.text('A bot is playing for you.'), findsOneWidget);
      expect(_playableCard, findsNothing);
      await tester.tap(find.text("I'm back"));
      await tester.pump();
      expect(room.calls, ['reclaimSeat']);
      expect(find.text("You'll take over after this trick"), findsOneWidget);
      expect(find.text("I'm back"), findsNothing);

      // Control is back at the trick boundary.
      room.emit(_state(s));
      await tester.pump();
      expect(find.byKey(const ValueKey('takeover-banner')), findsNothing);
      expect(_playableCard, findsWidgets);
    });

    testWidgets("a refused I'm back explains why", (tester) async {
      setScreen(tester, portrait);
      final room = FakeRoom(
        _state(_southOnTurnAfterATrick(), botControlled: {_s}),
      )..reclaimResult = 'Not connected. Try again in a moment.';
      await tester.pumpWidget(_table(room));
      await tester.pump();
      await tester.tap(find.text("I'm back"));
      await tester.pump();
      expect(
        find.text('Not connected. Try again in a moment.'),
        findsOneWidget,
      );
      expect(find.text("I'm back"), findsOneWidget);
    });
  });

  group('turn ring', () {
    testWidgets('drains, turns red for the last 5 s, then stops', (
      tester,
    ) async {
      setScreen(tester, portrait);
      final s = _eastOnTurn();
      final start = DateTime.now().millisecondsSinceEpoch;
      await _open(
        tester,
        _state(s, match: _match(s, turnDeadline: start + 8000)),
      );
      final ring = find.descendant(
        of: find.byKey(const ValueKey('plate-${Seats.east}')),
        matching: find.byKey(const ValueKey('turn-ring')),
      );
      expect(ring, findsOneWidget);
      final v0 = _ringValue(tester)!;
      expect(v0, closeTo(8 / 30, 0.02));
      expect(_ringColor(tester), Royal.gold);
      await tester.pump(const Duration(seconds: 2));
      final v1 = _ringValue(tester)!;
      expect(v1, lessThan(v0));
      expect(v1, closeTo(6 / 30, 0.02));
      await tester.pump(const Duration(seconds: 2));
      expect(_ringColor(tester), Colors.redAccent);
      await tester.pump(const Duration(seconds: 5));
      expect(_ringValue(tester), 0);
      // Stopped: no more frames are asked for.
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('steps once a second with animations off', (tester) async {
      setScreen(tester, portrait);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final s = _eastOnTurn();
      final start = DateTime.now().millisecondsSinceEpoch;
      await _open(
        tester,
        _state(s, match: _match(s, turnDeadline: start + 3000)),
      );
      final v0 = _ringValue(tester)!;
      await tester.pump(const Duration(milliseconds: 500));
      expect(_ringValue(tester), v0);
      await tester.pump(const Duration(milliseconds: 600));
      expect(_ringValue(tester), lessThan(v0));
      await tester.pump(const Duration(seconds: 3));
      expect(_ringValue(tester), 0);
    });

    testWidgets('no ring on a bot seat or while collecting', (tester) async {
      setScreen(tester, portrait);
      final s = _eastOnTurn();
      final room = await _open(
        tester,
        _state(
          s,
          botControlled: {Seats.east},
          match: _match(s, turnDeadline: _now + 20000),
        ),
      );
      expect(find.byKey(const ValueKey('turn-ring')), findsNothing);
      room.emit(_state(s, match: _match(s, turnDeadline: _now + 20000)));
      await tester.pump();
      expect(find.byKey(const ValueKey('turn-ring')), findsOneWidget);
    });
  });

  group('real names everywhere online', () {
    final labels = SeatLabels(
      _s,
      names: longNames.sublist(0, 3) + ['West bot'],
    );
    const priya = 'Priyanka Chatterjee';

    void noOfflineNames() {
      for (final n in ['East', 'West', 'North']) {
        expect(find.text(n), findsNothing, reason: n);
      }
      expect(find.textContaining('East '), findsNothing);
    }

    testWidgets('auction box, status line and plates', (tester) async {
      setScreen(tester, portrait);
      await _open(tester, _state(_eastHighBid(), names: _longWithBot));
      // In the header and in the auction box.
      expect(find.text('High bid 16 · $priya'), findsWidgets);
      expect(
        find.textContaining('Bartholomew Fitzgerald is bidding'),
        findsWidgets,
      );
      expect(find.text(priya), findsOneWidget);
      expect(find.text('West bot'), findsOneWidget);
      expect(find.text('Hand 1 · Room 482 913'), findsOneWidget);
      noOfflineNames();
    });

    testWidgets('header contract, waiting line and the last trick', (
      tester,
    ) async {
      setScreen(tester, portrait);
      final s = find2(
        (seed) => playUntil(
          eastBidsPlay(seed, TrumpChoice.hearts),
          (s) => s.turn == Seats.east && s.completedTricks.isNotEmpty,
        ),
      );
      await _open(tester, _state(s, names: _longWithBot));
      expect(find.text('$priya bid 16'), findsOneWidget);
      expect(find.text('$priya is playing…'), findsOneWidget);
      noOfflineNames();
      await tester.tap(find.text('Last trick'));
      await tester.pumpAndSettle();
      final t = s.completedTricks.last;
      expect(
        find.text(trickWonText(t.winner, t.points, _s, labels: labels)),
        findsOneWidget,
      );
      expect(find.textContaining('(led)'), findsOneWidget);
      noOfflineNames();
    });

    testWidgets('the hand result', (tester) async {
      setScreen(tester, portrait);
      final s = _handOver();
      await _open(
        tester,
        _state(
          s,
          names: _longWithBot,
          match: _match(s, pauseUntil: _now + 15000),
          handToAck: 1,
        ),
      );
      final r = s.lastHandResult!;
      expect(find.textContaining('$priya bid 16'), findsOneWidget);
      final trump = trumpResultText(
        r,
        _s,
        revealForced: r.revealForced,
        labels: labels,
      );
      expect(
        find.byWidgetPredicate((w) => w is SuitText && w.text == trump),
        findsOneWidget,
      );
      noOfflineNames();
    });

    testWidgets('the match result names the winners', (tester) async {
      setScreen(tester, portrait);
      final s = _finishedMatch();
      await _open(tester, _state(s, names: _longWithBot));
      final w = s.winnerTeam!;
      final expected = Seats.team(_s) == w
          ? 'You & Bartholomew Fitzgerald win the match'
          : '$priya & West bot win the match';
      expect(find.text(expected), findsOneWidget);
    });

    test('reveal texts use the labels; offline text is unchanged', () {
      final s = botRevealedThenSouth(TrumpChoice.hearts);
      final v = Engine.viewFor(s, _s);
      final by = v.revealedBy!;
      final off = SeatLabels(_s);
      expect(revealBannerText(v, _s, labels: off), revealBannerText(v, _s));
      expect(revealedByText(v, _s, labels: off), revealedByText(v, _s));
      expect(contractText(v, _s, labels: off), contractText(v, _s));
      final on = SeatLabels(_s, names: longNames);
      expect(revealBannerText(v, _s, labels: on), contains(on.name(by)));
      expect(revealedByText(v, _s, labels: on), contains(on.name(by)));
    });
  });

  group('no layout errors with long names', () {
    final cases = <String, OnlineRoomState Function()>{
      'auction': () => _state(_eastHighBid(), names: longNames),
      'east on turn, ring': () {
        final s = _eastOnTurn();
        return _state(
          s,
          names: longNames,
          botControlled: {Seats.west},
          match: _match(s, turnDeadline: _now + 20000),
        );
      },
      'my turn': () => _state(_southOnTurnAfterATrick(), names: longNames),
      'reconnecting': () {
        final s = _southOnTurnAfterATrick();
        return _state(
          s,
          names: longNames,
          connection: net.ConnectionStatus.reconnecting,
          match: _match(s, turnDeadline: _now + 20000),
        );
      },
      'takeover': () => _state(
        _southOnTurnAfterATrick(),
        names: longNames,
        botControlled: {_s, Seats.north},
      ),
      'not connected': () => _state(
        _eastOnTurn(),
        names: longNames,
        connection: net.ConnectionStatus.stopped,
      ),
      'collecting': () => _state(
        _southCompletes(),
        names: longNames,
        match: _completedTrick(),
        collecting: true,
      ),
      'hand result': () {
        final s = _handOver();
        return _state(
          s,
          names: longNames,
          match: _match(s, pauseUntil: _now + 15000),
          handToAck: 1,
        );
      },
      'match result': () => _state(_finishedMatch(), names: longNames),
    };
    for (final size in [portrait, const Size(740, 336), const Size(360, 640)]) {
      for (final e in cases.entries) {
        testWidgets('${e.key}, ${size.width.toInt()}x${size.height.toInt()}', (
          tester,
        ) async {
          setScreen(tester, size);
          await _open(tester, e.value());
          await tester.pump(const Duration(milliseconds: 100));
          expect(tester.takeException(), isNull);
          expect(find.byType(TableScreen), findsOneWidget);
          await tester.pump(const Duration(seconds: 2));
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
