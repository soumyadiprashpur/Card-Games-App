// Test support for the online poker screens: a fake room controller with
// the poker commands, poker room snapshots and match snapshots built from
// real engine states.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Card;
import 'package:poker_engine/poker_engine.dart';
import 'package:twentynine/src/app.dart';
import 'package:twentynine/src/online/online_providers.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/online_store.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/online/room_socket.dart';
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/ui/friends/friends_providers.dart';

import '../friends/friends_support.dart';
import '../test_helpers.dart';

/// [FakeRoomController] plus the poker commands (recorded in [calls]).
class FakePokerRoom extends FakeRoomController {
  FakePokerRoom([super.initial]);

  @override
  Future<String?> createPokerRoom(
    BotDifficulty bots, {
    int? seats,
    int? seat,
  }) async {
    calls.add('createPokerRoom(${bots.name},$seats)');
    final err = results['createPokerRoom'];
    if (err == null && roomOnSuccess != null) {
      emit(current.copyWith(room: () => roomOnSuccess));
    }
    return err;
  }

  @override
  Future<String?> setSeats(int seats) async {
    calls.add('setSeats($seats)');
    return results['setSeats'];
  }

  @override
  Future<String?> playPoker(PokerMove move) async {
    calls.add('playPoker(${move.toJson()['type']})');
    return results['playPoker'];
  }

  @override
  void continuePokerResult() {
    calls.add('continuePokerResult');
    final list = current.pokerResults;
    if (list.isEmpty) return;
    emit(current.copyWith(pokerResults: list.skip(1).toList()));
  }

  @override
  Future<String?> reclaimSeat() async {
    calls.add('reclaimSeat');
    return results['reclaimSeat'];
  }

  @override
  void retry() => calls.add('retry');

  @override
  Future<String?> leave() async {
    calls.add('leave');
    emit(
      current.copyWith(
        room: () => null,
        poker: () => null,
        pokerResults: const [],
        exit: () => const RoomExit(RoomExitKind.left, ''),
      ),
    );
    return null;
  }
}

const longPokerNames = [
  'Rahulkumar Sen',
  'Abcdefghijklmnop',
  'Priyanka Banerji',
  'Mmmmmmmmmmmmmmmm',
  'Christopher Columbus',
  'Anastasia Romanova',
  'Bartholomew Smith',
  'Rajeshwari Iyer',
  'Siddharth Malhotra',
  'Gabriella Fernandes',
];

RoomSeat pokerHuman(
  int seat,
  String name, {
  bool ready = false,
  bool connected = true,
  bool away = false,
  bool botControlled = false,
  int wins = 0,
}) => RoomSeat(
  seat: seat,
  kind: SeatKind.human,
  playerId: 'p$seat',
  name: name,
  ready: ready,
  connected: connected,
  botControlled: botControlled,
  away: away,
  leftMatch: false,
  wins: wins,
);

RoomSeat pokerBot(int seat) => RoomSeat(
  seat: seat,
  kind: SeatKind.bot,
  playerId: 'b$seat',
  name: 'Bot',
  ready: true,
  connected: true,
  botControlled: true,
  away: false,
  leftMatch: false,
  wins: 0,
);

/// A poker room with [seats]; me at [you], the host at [host]. Seats
/// default to me (Rahul) at 0 and empty seats.
RoomSnapshot pokerRoom({
  String code = '555123',
  int count = 6,
  int you = 0,
  int host = 0,
  List<RoomSeat>? seats,
  RoomStatus status = RoomStatus.lobby,
  BotDifficulty bots = BotDifficulty.easy,
  int matchNo = 0,
}) {
  final s =
      seats ??
      [pokerHuman(0, 'Rahul'), for (var i = 1; i < count; i++) emptySeat(i)];
  return RoomSnapshot(
    roomId: 'r_poker',
    code: code,
    status: status,
    hostPlayerId: s[host].playerId,
    botDifficulty: bots,
    youPlayerId: s[you].playerId,
    youSeat: you,
    seats: s,
    teamWins: const [0, 0],
    matchNo: matchNo,
    game: OnlineGame.poker,
    seatCount: s.length,
  );
}

/// Every seat taken: me plus long-named friends and bots.
RoomSnapshot fullPokerRoom(
  int count, {
  RoomStatus status = RoomStatus.lobby,
  int matchNo = 0,
}) => pokerRoom(
  status: status,
  matchNo: matchNo,
  seats: [
    for (var i = 0; i < count; i++)
      i.isOdd && i > 6
          ? pokerBot(i)
          : pokerHuman(
              i,
              longPokerNames[i],
              ready: i.isEven,
              connected: i != 3,
              wins: i == 2 ? 3 : 0,
            ),
  ],
);

/// A match snapshot for my seat [me] of [s]. [myTurnLegal]: send the
/// engine's legal actions (only valid when it is my turn).
OnlinePokerMatch pokerMatchOf(
  PokerState s, {
  int me = 0,
  int? turnDeadline,
  int? turnLimitMs,
  int? pauseUntil,
  HandAckStatus? handAck,
  int matchNo = 1,
}) {
  final view = PokerEngine.viewFor(s, me);
  return OnlinePokerMatch(
    roomId: 'r_poker',
    matchNo: matchNo,
    stateVersion: s.stateVersion,
    view: view,
    legal: s.turn == me ? view.legal : PokerLegalActions.none,
    turnSeat: s.turn,
    turnDeadline: turnDeadline,
    turnLimitMs: turnLimitMs,
    pauseUntil: pauseUntil,
    handAck: handAck,
    serverNow: DateTime.now().millisecondsSinceEpoch,
    seats: const [],
  );
}

OnlineRoomState pokerInRoom(
  RoomSnapshot room, {
  OnlinePokerMatch? poker,
  List<PokerHandResult> results = const [],
  ConnectionStatus connection = ConnectionStatus.online,
}) => OnlineRoomState(
  connection: connection,
  room: room,
  poker: poker,
  pokerResults: results,
);

Finder byKey(String k) => find.byKey(ValueKey(k));

/// The whole app with a [FakePokerRoom].
class PokerHarness {
  PokerHarness({
    OnlineRoomState initial = const OnlineRoomState(),
    String? displayName = 'Rahul',
    this.activeRoom,
  }) : fake = FakePokerRoom(initial),
       store = MemoryOnlineStore(
         identity: OnlineIdentity(uid: testUid, displayName: displayName),
         activeRoom: activeRoom,
       );

  final FakePokerRoom fake;
  final MemoryOnlineStore store;
  final ActiveRoom? activeRoom;
  final ShareLog share = ShareLog();

  Widget app() => ProviderScope(
    overrides: [
      ...testOverrides(MemoryLocalStore()),
      onlineStoreProvider.overrideWithValue(store),
      initialActiveRoomProvider.overrideWithValue(activeRoom),
      onlineRoomProvider.overrideWith(() => fake),
      inviteSharerProvider.overrideWithValue(share.call),
    ],
    child: const TwentyNineApp(),
  );

  Future<void> pump(WidgetTester tester, {Size size = portrait}) async {
    fake.resumeOnConnect = activeRoom != null;
    setScreen(tester, size);
    await tester.pumpWidget(app());
    await tester.pump();
  }
}
