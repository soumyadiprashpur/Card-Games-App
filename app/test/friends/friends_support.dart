// Test support for the friends screens: a fake OnlineRoomController whose
// state the test sets directly, room snapshot builders, and an app harness.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/app.dart';
import 'package:twentynine/src/online/online_providers.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/online_store.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/online/room_socket.dart';
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/persistence/saved_match.dart';
import 'package:twentynine/src/ui/friends/friends_providers.dart';

import '../test_helpers.dart';

const testUid = '11111111-2222-4333-8444-555555555555';

/// A controller with no socket: tests drive [state] with [emit] and read
/// the commands the UI sent from [calls].
class FakeRoomController extends OnlineRoomController {
  FakeRoomController([this.initial = const OnlineRoomState()]);

  final OnlineRoomState initial;
  final List<String> calls = [];

  /// Result per command name ('createRoom', 'joinRoom', 'start', …);
  /// missing means success (null).
  final Map<String, String?> results = {};

  /// What `connect()` sets the connection to.
  ConnectionStatus connectTo = ConnectionStatus.online;

  /// Like the real controller with a saved room: `connect()` sets resuming.
  bool resumeOnConnect = false;

  /// Room state applied when createRoom / joinRoom succeed.
  RoomSnapshot? roomOnSuccess;

  @override
  OnlineRoomState build() => initial;

  void emit(OnlineRoomState s) => state = s;
  OnlineRoomState get current => state;

  Future<String?> _result(String name, String call) async {
    calls.add(call);
    return results[name];
  }

  @override
  Future<String?> connect() async {
    calls.add('connect');
    state = state.copyWith(
      connection: connectTo,
      exit: () => null,
      resuming: resumeOnConnect && !state.inRoom,
    );
    return connectTo == ConnectionStatus.online ? null : 'not connected';
  }

  @override
  void reconnectNow() => calls.add('reconnectNow');

  @override
  Future<void> disconnect() async {
    calls.add('disconnect');
    state = state.copyWith(connection: ConnectionStatus.stopped);
  }

  Future<String?> _enter(String name, String call) async {
    final err = await _result(name, call);
    if (err == null && roomOnSuccess != null) {
      state = state.copyWith(room: () => roomOnSuccess);
    }
    return err;
  }

  @override
  Future<String?> createRoom(BotDifficulty bots, {int? seat}) =>
      _enter('createRoom', 'createRoom(${bots.name})');

  @override
  Future<String?> joinRoom(String code, {int? seat}) =>
      _enter('joinRoom', 'joinRoom($code)');

  @override
  Future<String?> sit(int seat) => _result('sit', 'sit($seat)');
  @override
  Future<String?> swap(int a, int b) => _result('swap', 'swap($a,$b)');
  @override
  Future<String?> kick(int seat) => _result('kick', 'kick($seat)');
  @override
  Future<String?> setBots(BotDifficulty d) =>
      _result('setBots', 'setBots(${d.name})');
  @override
  Future<String?> setReady(bool ready) =>
      _result('setReady', 'setReady($ready)');
  @override
  Future<String?> start({bool botForAbsent = false}) =>
      _result('start', botForAbsent ? 'start(botForAbsent)' : 'start');
  @override
  Future<String?> rematch() => _result('rematch', 'rematch');

  @override
  Future<String?> leave() async {
    calls.add('leave');
    state = state.copyWith(
      room: () => null,
      match: () => null,
      exit: () => const RoomExit(RoomExitKind.left, ''),
    );
    return null;
  }

  @override
  void clearExit() {
    calls.add('clearExit');
    state = state.copyWith(exit: () => null);
  }

  @override
  void clearError() => state = state.copyWith(error: () => null);
  @override
  void clearNotice() => state = state.copyWith(notice: () => null);
}

RoomSeat human(
  int seat,
  String name, {
  bool ready = false,
  bool connected = true,
  bool away = false,
}) => RoomSeat(
  seat: seat,
  kind: SeatKind.human,
  playerId: 'p$seat',
  name: name,
  ready: ready,
  connected: connected,
  botControlled: false,
  away: away,
  leftMatch: false,
);

RoomSeat emptySeat(int seat) => RoomSeat(
  seat: seat,
  kind: SeatKind.empty,
  ready: false,
  connected: false,
  botControlled: false,
  away: false,
  leftMatch: false,
);

RoomSeat botSeat(int seat) => RoomSeat(
  seat: seat,
  kind: SeatKind.bot,
  playerId: 'b$seat',
  name: 'Bot',
  ready: true,
  connected: true,
  botControlled: true,
  away: false,
  leftMatch: false,
);

/// A room where I sit in [you]. Seats default to: me (Rahul) at 0, empty
/// elsewhere. The host is seat [host].
RoomSnapshot roomWith({
  String code = '482913',
  int you = 0,
  int host = 0,
  List<RoomSeat>? seats,
  RoomStatus status = RoomStatus.lobby,
  BotDifficulty bots = BotDifficulty.easy,
  int matchNo = 0,
  List<int> teamWins = const [0, 0],
}) {
  final s =
      seats ?? [human(0, 'Rahul'), emptySeat(1), emptySeat(2), emptySeat(3)];
  return RoomSnapshot(
    roomId: 'r_test',
    code: code,
    status: status,
    hostPlayerId: s[host].playerId,
    botDifficulty: bots,
    youPlayerId: s[you].playerId,
    youSeat: you,
    seats: s,
    teamWins: teamWins,
    matchNo: matchNo,
  );
}

OnlineRoomState inRoom(RoomSnapshot room) =>
    OnlineRoomState(connection: ConnectionStatus.online, room: room);

/// Shared texts and the last shared invite.
class ShareLog {
  final List<(String, String)> shared = [];
  Future<void> call(String text, String subject) async =>
      shared.add((text, subject));
}

/// The whole app with a fake room controller.
class FriendsHarness {
  FriendsHarness({
    OnlineRoomState initial = const OnlineRoomState(),
    String? displayName = 'Rahul',
    this.activeRoom,
    this.initialMatch,
  }) : _fake = FakeRoomController(initial),
       store = MemoryOnlineStore(
         identity: OnlineIdentity(uid: testUid, displayName: displayName),
         activeRoom: activeRoom,
       );

  late final FakeRoomController fake = _fake
    ..resumeOnConnect = activeRoom != null;
  final FakeRoomController _fake;
  final MemoryOnlineStore store;
  final ActiveRoom? activeRoom;
  final SavedMatch? initialMatch;
  final ShareLog share = ShareLog();

  Widget app() => ProviderScope(
    overrides: [
      ...testOverrides(MemoryLocalStore(), initial: initialMatch),
      onlineStoreProvider.overrideWithValue(store),
      initialActiveRoomProvider.overrideWithValue(activeRoom),
      onlineRoomProvider.overrideWith(() => fake),
      inviteSharerProvider.overrideWithValue(share.call),
    ],
    child: const TwentyNineApp(),
  );

  Future<void> pump(WidgetTester tester, {Size size = portrait}) async {
    setScreen(tester, size);
    await tester.pumpWidget(app());
    await tester.pump();
  }
}

GoRouter routerOf(WidgetTester tester) =>
    GoRouter.of(tester.element(find.byType(Scaffold).first));

String locationOf(WidgetTester tester) =>
    routerOf(tester).routerDelegate.currentConfiguration.uri.toString();

Future<void> goTo(WidgetTester tester, String path) async {
  routerOf(tester).go(path);
  await tester.pumpAndSettle();
}

/// The button (of any kind) whose label contains [text].
Finder buttonWith(String text) => find.ancestor(
  of: find.text(text),
  matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
);

bool isEnabled(WidgetTester tester, Finder button) =>
    tester.widget<ButtonStyleButton>(button.first).onPressed != null;
