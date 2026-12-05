// Builders for online table states (room, match, controller state) and a
// fake room controller, shared by the online status tests.
import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/online/room_socket.dart' as net;
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/table/online_table_source.dart';
import 'package:twentynine/src/ui/table_screen.dart';
import 'package:twentynine/src/ui/theme.dart';

import '../test_helpers.dart';
import '../ui_states.dart';

const me = Seats.south;

/// A room controller without a socket: tests set [state] with [emit].
class StatusRoom extends OnlineRoomController {
  StatusRoom(this._initial);
  final OnlineRoomState _initial;
  final calls = <String>[];

  @override
  OnlineRoomState build() => _initial;

  void emit(OnlineRoomState s) => state = s;
  OnlineRoomState get current => state;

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
  Future<String?> rematch() async {
    calls.add('rematch');
    return null;
  }

  @override
  void clearHostChange() {
    calls.add('clearHostChange');
    super.clearHostChange();
  }

  @override
  void setCollecting(bool value) => state = state.copyWith(collecting: value);
}

RoomSeat seatOf(int i, String? name, {bool ready = true}) => name == null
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
        ready: ready,
        connected: true,
        botControlled: false,
        away: false,
        leftMatch: false,
      );

/// South (me) is Soumya; Priya East, Rahul North, a bot West.
RoomSnapshot statusRoom({
  RoomStatus status = RoomStatus.playing,
  List<String?> names = const ['Soumya', 'Priya', 'Rahul', null],
  Set<int> ready = const {0, 1, 2},
  int? idleClosesAt,
  int? expiresAt,
  int matchNo = 1,
}) => RoomSnapshot(
  roomId: 'r1',
  code: '482913',
  status: status,
  hostPlayerId: 'p0',
  botDifficulty: BotDifficulty.easy,
  youPlayerId: 'p0',
  youSeat: me,
  seats: [
    for (var i = 0; i < 4; i++) seatOf(i, names[i], ready: ready.contains(i)),
  ],
  teamWins: const [0, 0],
  matchNo: matchNo,
  idleClosesAt: idleClosesAt,
  expiresAt: expiresAt,
);

final nowMs = DateTime.now().millisecondsSinceEpoch;

OnlineMatch statusMatch(
  MatchState s, {
  int? turnDeadline,
  int? turnLimitMs,
  int? pauseUntil,
  bool canSkip = false,
  SkipStatus? skip,
  HandAckStatus? handAck,
}) => OnlineMatch(
  roomId: 'r1',
  matchNo: 1,
  stateVersion: s.stateVersion,
  view: Engine.viewFor(s, me),
  legal: s.turn == me ? Engine.legalActions(s, me) : const [],
  turnSeat: s.turn,
  turnDeadline: turnDeadline,
  pauseUntil: pauseUntil,
  serverNow: nowMs,
  canSkip: canSkip,
  skip: skip,
  seats: const [],
  events: const [],
  previousView: null,
  turnLimitMs: turnLimitMs,
  handAck: handAck,
);

OnlineRoomState statusState(
  OnlineMatch match, {
  RoomSnapshot? room,
  net.ConnectionStatus connection = net.ConnectionStatus.online,
  int? handToAck,
  int reconnectAttempt = 0,
  DateTime? nextRetryAt,
  bool serverUnreachable = false,
  HostChange? hostChange,
}) => OnlineRoomState(
  connection: connection,
  room: room ?? statusRoom(),
  match: match,
  handToAck: handToAck,
  reconnectAttempt: reconnectAttempt,
  nextRetryAt: nextRetryAt,
  serverUnreachable: serverUnreachable,
  hostChange: hostChange,
);

/// The first hand (East bid) has just ended.
MatchState firstHandOver() {
  var s = eastBidsPlay(4, TrumpChoice.hearts);
  while (s.handNumber == 1) {
    s = stepNoReveal(s);
  }
  return s;
}

/// Play under way with South on turn, no Reveal / Claim pair button.
MatchState southPlays() => find2(
  (seed) => playUntil(
    eastBidsPlay(seed, TrumpChoice.hearts),
    (s) =>
        s.turn == me &&
        s.completedTricks.isNotEmpty &&
        !Engine.legalActions(s, me).contains(const CallRevealMove()) &&
        !Engine.legalActions(s, me).contains(const ClaimPairMove()),
  ),
);

MatchState finishedMatch() {
  var s = Engine.newMatch(matchSeed: 29, firstDealer: Seats.west);
  for (var i = 0; i < 20000 && s.phase != Phase.matchEnd; i++) {
    s = step(s);
  }
  return s;
}

/// At match end the final hand's result shows first: press its Continue
/// (when it is up) to get to the match result.
Future<void> passFinalHand(WidgetTester tester) async {
  if (find.textContaining('· final hand').evaluate().isEmpty) return;
  await tester.tap(find.byKey(const ValueKey('hand-continue')));
  await tester.pump();
}

/// The online table on [room], as `/room/:code/table` mounts it. At match
/// end it goes past the final hand's result unless [finalHand].
Future<void> openOnlineTable(
  WidgetTester tester,
  StatusRoom room, {
  Size size = portrait,
  bool finalHand = false,
}) async {
  setScreen(tester, size);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...testOverrides(MemoryLocalStore()),
        onlineRoomProvider.overrideWith(() => room),
      ],
      child: MaterialApp(
        theme: Royal.theme(),
        home: const OnlineTableScope(child: TableScreen()),
      ),
    ),
  );
  await tester.pump();
  if (!finalHand) await passFinalHand(tester);
}

/// The button (of any kind) whose label is [text].
Finder buttonLabelled(String text) => find.ancestor(
  of: find.text(text),
  matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
);

bool enabled(WidgetTester tester, Finder button) =>
    tester.widget<ButtonStyleButton>(button.first).onPressed != null;
