/// Client-side models of the online protocol v1 (docs/friends/server.md §4).
///
/// These mirror `server/lib/src/protocol/*` field for field. The app must not
/// import the server package; `test/online/protocol_compat_test.dart`
/// round-trips every message through the server's own codecs so any drift
/// fails a test.
///
/// Parsing of server messages is lenient where it is safe: an unknown `t`
/// gives `null` (ignored, server.md §4.1), an unknown error code becomes
/// [ErrorCode.unknown], and unknown fields are ignored.
library;

import 'package:engine_29/engine_29.dart';
import 'package:poker_engine/poker_engine.dart'
    show PokerConfig, PokerLegalActions, PokerMove, PokerSeatView;

/// Protocol version sent in `hello`.
const int protocolVersion = 1;

/// The game a room plays. [wire] is the protocol name.
enum OnlineGame {
  twentyNine('29'),
  poker('poker');

  const OnlineGame(this.wire);
  final String wire;

  /// Unknown or absent → 29 (older servers only had 29).
  static OnlineGame fromWire(Object? v) =>
      v == 'poker' ? OnlineGame.poker : OnlineGame.twentyNine;
}

/// The games this app can play, sent as `hello.games` by the app's socket.
const List<String> supportedGames = ['29', 'poker'];

/// Seat count range of a poker room (`createRoom{seats}`, `setSeats`).
const int minPokerSeats = PokerConfig.minSeats;
const int maxPokerSeats = PokerConfig.maxSeats;

/// Seats of a new poker room when none are given (the server's default).
const int defaultPokerSeats = 6;

/// Difficulty of the bots that fill empty seats (per room).
enum BotDifficulty {
  easy,
  hard;

  static BotDifficulty fromWire(Object? v) =>
      v == 'hard' ? BotDifficulty.hard : BotDifficulty.easy;
}

/// Error and reject codes (server.md §4.7). [wire] is the snake_case name.
enum ErrorCode {
  badRequest('bad_request'),
  unauthenticated('unauthenticated'),
  tokenExpired('token_expired'),
  upgradeRequired('upgrade_required'),
  rateLimited('rate_limited'),
  roomNotFound('room_not_found'),
  roomFull('room_full'),
  roomInProgress('room_in_progress'),
  alreadyInRoom('already_in_room'),
  notHost('not_host'),
  notInRoom('not_in_room'),
  seatTaken('seat_taken'),
  notReady('not_ready'),
  staleVersion('stale_version'),
  notYourTurn('not_your_turn'),
  illegalMove('illegal_move'),
  matchOver('match_over'),
  seatBotControlled('seat_bot_controlled'),
  roomMoved('room_moved'),
  roomBusy('room_busy'),
  storageUnavailable('storage_unavailable'),
  serverFull('server_full'),
  internal('internal'),

  /// A code this app version does not know (newer server).
  unknown('unknown');

  const ErrorCode(this.wire);
  final String wire;

  static ErrorCode fromWire(Object? wire) => values.firstWhere(
    (c) => c.wire == wire && c != unknown,
    orElse: () => unknown,
  );
}

// ===================================================================
// Client → server
// ===================================================================

sealed class ClientMessage {
  const ClientMessage({this.rid});

  /// Request id (≤ 36 chars); the server echoes it as `re` in its reply.
  final String? rid;

  String get t;
  Map<String, Object?> body();

  /// A copy with request id [rid] (the socket assigns one when sending).
  ClientMessage withRid(String rid);

  Map<String, Object?> toJson() => {
    't': t,
    if (rid != null) 'rid': rid,
    ...body(),
  };

  /// Parses a client message (used by tests and fakes). Throws on bad input.
  static ClientMessage fromJson(Map<String, Object?> j) {
    final rid = j['rid'] as String?;
    int? optInt(String k) => j[k] as int?;
    return switch (j['t']) {
      'hello' => HelloMsg(
        rid: rid,
        protocol: j['protocol'] as int,
        token: j['token'] as String,
        appVersion: j['appVersion'] as String,
        name: j['name'] as String,
        roomId: j['roomId'] as String?,
        lastVersion: optInt('lastVersion'),
        games: (j['games'] as List?)?.cast<String>(),
      ),
      'createRoom' => CreateRoomMsg(
        rid: rid,
        botDifficulty: BotDifficulty.fromWire(j['botDifficulty']),
        seat: optInt('seat'),
        game: OnlineGame.fromWire(j['game']),
        seats: optInt('seats'),
      ),
      'setSeats' => SetSeatsMsg(rid: rid, seats: j['seats'] as int),
      'pokerAction' => PokerActionMsg(
        rid: rid,
        actionId: j['actionId'] as String,
        expectedVersion: j['expectedVersion'] as int,
        move: PokerMove.fromJson((j['move'] as Map).cast<String, Object?>()),
      ),
      'joinRoom' => JoinRoomMsg(
        rid: rid,
        code: j['code'] as String,
        seat: optInt('seat'),
      ),
      'sit' => SitMsg(rid: rid, seat: j['seat'] as int),
      'swap' => SwapMsg(rid: rid, a: j['a'] as int, b: j['b'] as int),
      'kick' => KickMsg(rid: rid, playerId: j['playerId'] as String),
      'setBots' => SetBotsMsg(
        rid: rid,
        botDifficulty: BotDifficulty.fromWire(j['botDifficulty']),
      ),
      'ready' => ReadyMsg(rid: rid, ready: j['ready'] as bool),
      'start' => StartMsg(rid: rid, botForAbsent: j['botForAbsent'] == true),
      'action' => ActionMsg(
        rid: rid,
        actionId: j['actionId'] as String,
        expectedVersion: j['expectedVersion'] as int,
        move: Move.fromJson((j['move'] as Map).cast<String, Object?>()),
      ),
      'handAck' => HandAckMsg(rid: rid, handNumber: j['handNumber'] as int),
      'reclaimSeat' => ReclaimSeatMsg(rid: rid),
      'skipVote' => SkipVoteMsg(rid: rid, accept: j['accept'] as bool),
      'leave' => LeaveMsg(rid: rid),
      'ping' => PingMsg(rid: rid, ts: j['ts'] as int),
      final t => throw FormatException('Unknown client message type: $t'),
    };
  }
}

class HelloMsg extends ClientMessage {
  const HelloMsg({
    super.rid,
    this.protocol = protocolVersion,
    required this.token,
    required this.appVersion,
    required this.name,
    this.roomId,
    this.lastVersion,
    this.games,
  });
  final int protocol;
  final String token;
  final String appVersion;
  final String name;

  /// Resume this room (the unguessable id, not the code).
  final String? roomId;
  final int? lastVersion;

  /// Games this client can play ([supportedGames]). Absent = only 29; the
  /// server refuses to seat such a client in a poker room.
  final List<String>? games;
  @override
  String get t => 'hello';
  @override
  HelloMsg withRid(String rid) => HelloMsg(
    rid: rid,
    protocol: protocol,
    token: token,
    appVersion: appVersion,
    name: name,
    roomId: roomId,
    lastVersion: lastVersion,
    games: games,
  );
  @override
  Map<String, Object?> body() => {
    'protocol': protocol,
    'token': token,
    'appVersion': appVersion,
    'name': name,
    if (roomId != null) 'roomId': roomId,
    if (lastVersion != null) 'lastVersion': lastVersion,
    if (games != null) 'games': games,
  };
}

class CreateRoomMsg extends ClientMessage {
  const CreateRoomMsg({
    super.rid,
    required this.botDifficulty,
    this.seat,
    this.game = OnlineGame.twentyNine,
    this.seats,
  });
  final BotDifficulty botDifficulty;
  final int? seat;

  /// Sent only for poker (absent = 29, as older clients send it).
  final OnlineGame game;

  /// Poker only: number of seats, [minPokerSeats]..[maxPokerSeats].
  final int? seats;
  @override
  String get t => 'createRoom';
  @override
  CreateRoomMsg withRid(String rid) => CreateRoomMsg(
    rid: rid,
    botDifficulty: botDifficulty,
    seat: seat,
    game: game,
    seats: seats,
  );
  @override
  Map<String, Object?> body() => {
    'botDifficulty': botDifficulty.name,
    if (seat != null) 'seat': seat,
    if (game != OnlineGame.twentyNine) 'game': game.wire,
    if (seats != null) 'seats': seats,
  };
}

/// Poker lobby, host only: change the number of seats. Shrinking moves
/// players in removed seats to free seats (bots there are dropped); with
/// more players than seats the server answers `room_full`.
class SetSeatsMsg extends ClientMessage {
  const SetSeatsMsg({super.rid, required this.seats});
  final int seats;
  @override
  String get t => 'setSeats';
  @override
  SetSeatsMsg withRid(String rid) => SetSeatsMsg(rid: rid, seats: seats);
  @override
  Map<String, Object?> body() => {'seats': seats};
}

/// A poker move (poker rooms only). Amounts are street totals.
class PokerActionMsg extends ClientMessage {
  const PokerActionMsg({
    super.rid,
    required this.actionId,
    required this.expectedVersion,
    required this.move,
  });
  final String actionId;
  final int expectedVersion;
  final PokerMove move;
  @override
  String get t => 'pokerAction';
  @override
  PokerActionMsg withRid(String rid) => PokerActionMsg(
    rid: rid,
    actionId: actionId,
    expectedVersion: expectedVersion,
    move: move,
  );
  @override
  Map<String, Object?> body() => {
    'actionId': actionId,
    'expectedVersion': expectedVersion,
    'move': move.toJson(),
  };
}

class JoinRoomMsg extends ClientMessage {
  const JoinRoomMsg({super.rid, required this.code, this.seat});
  final String code;
  final int? seat;
  @override
  String get t => 'joinRoom';
  @override
  JoinRoomMsg withRid(String rid) =>
      JoinRoomMsg(rid: rid, code: code, seat: seat);
  @override
  Map<String, Object?> body() => {'code': code, if (seat != null) 'seat': seat};
}

class SitMsg extends ClientMessage {
  const SitMsg({super.rid, required this.seat});
  final int seat;
  @override
  String get t => 'sit';
  @override
  SitMsg withRid(String rid) => SitMsg(rid: rid, seat: seat);
  @override
  Map<String, Object?> body() => {'seat': seat};
}

class SwapMsg extends ClientMessage {
  const SwapMsg({super.rid, required this.a, required this.b});
  final int a;
  final int b;
  @override
  String get t => 'swap';
  @override
  SwapMsg withRid(String rid) => SwapMsg(rid: rid, a: a, b: b);
  @override
  Map<String, Object?> body() => {'a': a, 'b': b};
}

class KickMsg extends ClientMessage {
  const KickMsg({super.rid, required this.playerId});
  final String playerId;
  @override
  String get t => 'kick';
  @override
  KickMsg withRid(String rid) => KickMsg(rid: rid, playerId: playerId);
  @override
  Map<String, Object?> body() => {'playerId': playerId};
}

class SetBotsMsg extends ClientMessage {
  const SetBotsMsg({super.rid, required this.botDifficulty});
  final BotDifficulty botDifficulty;
  @override
  String get t => 'setBots';
  @override
  SetBotsMsg withRid(String rid) =>
      SetBotsMsg(rid: rid, botDifficulty: botDifficulty);
  @override
  Map<String, Object?> body() => {'botDifficulty': botDifficulty.name};
}

/// Lobby ready flag; after a match it is also the rematch vote.
class ReadyMsg extends ClientMessage {
  const ReadyMsg({super.rid, required this.ready});
  final bool ready;
  @override
  String get t => 'ready';
  @override
  ReadyMsg withRid(String rid) => ReadyMsg(rid: rid, ready: ready);
  @override
  Map<String, Object?> body() => {'ready': ready};
}

class StartMsg extends ClientMessage {
  const StartMsg({super.rid, this.botForAbsent = false});

  /// Start even though seated friends are offline: a bot plays each
  /// offline seat until that player reconnects (it stays theirs).
  final bool botForAbsent;
  @override
  String get t => 'start';
  @override
  StartMsg withRid(String rid) =>
      StartMsg(rid: rid, botForAbsent: botForAbsent);
  @override
  Map<String, Object?> body() =>
      botForAbsent ? const {'botForAbsent': true} : const {};
}

/// A game move. There is deliberately no seat: the server takes it from the
/// authenticated connection.
class ActionMsg extends ClientMessage {
  const ActionMsg({
    super.rid,
    required this.actionId,
    required this.expectedVersion,
    required this.move,
  });
  final String actionId;
  final int expectedVersion;
  final Move move;
  @override
  String get t => 'action';
  @override
  ActionMsg withRid(String rid) => ActionMsg(
    rid: rid,
    actionId: actionId,
    expectedVersion: expectedVersion,
    move: move,
  );
  @override
  Map<String, Object?> body() => {
    'actionId': actionId,
    'expectedVersion': expectedVersion,
    'move': move.toJson(),
  };
}

class HandAckMsg extends ClientMessage {
  const HandAckMsg({super.rid, required this.handNumber});
  final int handNumber;
  @override
  String get t => 'handAck';
  @override
  HandAckMsg withRid(String rid) =>
      HandAckMsg(rid: rid, handNumber: handNumber);
  @override
  Map<String, Object?> body() => {'handNumber': handNumber};
}

class ReclaimSeatMsg extends ClientMessage {
  const ReclaimSeatMsg({super.rid});
  @override
  String get t => 'reclaimSeat';
  @override
  ReclaimSeatMsg withRid(String rid) => ReclaimSeatMsg(rid: rid);
  @override
  Map<String, Object?> body() => const {};
}

class SkipVoteMsg extends ClientMessage {
  const SkipVoteMsg({super.rid, required this.accept});
  final bool accept;
  @override
  String get t => 'skipVote';
  @override
  SkipVoteMsg withRid(String rid) => SkipVoteMsg(rid: rid, accept: accept);
  @override
  Map<String, Object?> body() => {'accept': accept};
}

class LeaveMsg extends ClientMessage {
  const LeaveMsg({super.rid});
  @override
  String get t => 'leave';
  @override
  LeaveMsg withRid(String rid) => LeaveMsg(rid: rid);
  @override
  Map<String, Object?> body() => const {};
}

class PingMsg extends ClientMessage {
  const PingMsg({super.rid, required this.ts});
  final int ts;
  @override
  String get t => 'ping';
  @override
  PingMsg withRid(String rid) => PingMsg(rid: rid, ts: ts);
  @override
  Map<String, Object?> body() => {'ts': ts};
}

// ===================================================================
// Server → client
// ===================================================================

List<Map<String, Object?>> _objs(Object? v) => [
  for (final e in (v as List? ?? const [])) (e as Map).cast<String, Object?>(),
];

sealed class ServerMessage {
  const ServerMessage({this.re});

  /// Echo of the request's `rid` (direct replies only).
  final String? re;

  String get t;
  Map<String, Object?> body();

  Map<String, Object?> toJson() => {
    't': t,
    if (re != null) 're': re,
    ...body(),
  };

  /// Parses a server message. Returns null for an unknown `t` (ignored).
  /// Throws (FormatException / TypeError) on a malformed known message.
  static ServerMessage? fromJson(Map<String, Object?> j) {
    final re = j['re'] as String?;
    return switch (j['t']) {
      'welcome' => WelcomeMsg(
        re: re,
        uid: j['uid'] as String,
        name: j['name'] as String,
        serverNow: j['serverNow'] as int,
        protocol: j['protocol'] as int? ?? protocolVersion,
        roomId: j['roomId'] as String?,
      ),
      'room' => RoomMsg(re: re, room: RoomSnapshot.fromJson(j)),
      'state' => StateMsg(
        re: re,
        roomId: j['roomId'] as String,
        stateVersion: j['stateVersion'] as int,
        view: SeatView.fromJson((j['view'] as Map).cast<String, Object?>()),
        legal: [for (final m in _objs(j['legal'])) Move.fromJson(m)],
        turnSeat: j['turnSeat'] as int?,
        turnDeadline: j['turnDeadline'] as int?,
        pauseUntil: j['pauseUntil'] as int?,
        serverNow: j['serverNow'] as int,
        canSkip: j['canSkip'] as bool? ?? false,
        skip: j['skip'] == null
            ? null
            : SkipStatus.fromJson((j['skip'] as Map).cast<String, Object?>()),
        turnLimitMs: j['turnLimitMs'] as int?,
        handAck: j['handAck'] is Map
            ? HandAckStatus.fromJson(
                (j['handAck'] as Map).cast<String, Object?>(),
              )
            : null,
        seats: [for (final s in _objs(j['seats'])) SeatStatus.fromJson(s)],
        events: [for (final e in _objs(j['events'])) RoomEvent.fromJson(e)],
      ),
      'pokerState' => PokerStateMsg.fromJson(j),
      'actionResult' => ActionResultMsg(
        re: re,
        actionId: j['actionId'] as String,
        accepted: j['accepted'] as bool,
        duplicate: j['duplicate'] as bool? ?? false,
        code: j['code'] == null ? null : ErrorCode.fromWire(j['code']),
        stateVersion: j['stateVersion'] as int,
        retryable: j['retryable'] as bool? ?? false,
      ),
      'error' => ErrorMsg(
        re: re,
        code: ErrorCode.fromWire(j['code']),
        message: j['message'] as String? ?? '',
        retryable: j['retryable'] as bool? ?? false,
        retryAfterMs: j['retryAfterMs'] as int?,
        minAppVersion: j['minAppVersion'] as String?,
        roomId: j['roomId'] as String?,
      ),
      'pong' => PongMsg(
        re: re,
        ts: j['ts'] as int,
        serverNow: j['serverNow'] as int,
      ),
      'hostChanged' => HostChangedMsg(
        playerId: j['playerId'] as String?,
        name: j['name'] as String?,
        previousPlayerId: j['previousPlayerId'] as String?,
        previousName: j['previousName'] as String?,
        reason: j['reason'] as String? ?? 'left',
      ),
      'kicked' => const KickedMsg(),
      'left' => LeftMsg(re: re),
      'roomClosed' => RoomClosedMsg(reason: j['reason'] as String? ?? 'idle'),
      'serverRestarting' => ServerRestartingMsg(
        retryAfterMs: j['retryAfterMs'] as int? ?? 1000,
      ),
      _ => null,
    };
  }
}

class WelcomeMsg extends ServerMessage {
  const WelcomeMsg({
    super.re,
    required this.uid,
    required this.name,
    required this.serverNow,
    this.protocol = protocolVersion,
    this.roomId,
  });
  final String uid;

  /// The display name the server will show (sanitized).
  final String name;
  final int serverNow;
  final int protocol;

  /// Set when this uid is seated in an open room.
  final String? roomId;
  @override
  String get t => 'welcome';
  @override
  Map<String, Object?> body() => {
    'uid': uid,
    'name': name,
    'serverNow': serverNow,
    'protocol': protocol,
    if (roomId != null) 'roomId': roomId,
  };
}

/// Kind of a lobby seat.
enum SeatKind { empty, human, bot }

/// One seat in the `room` message. Never carries a uid.
class RoomSeat {
  const RoomSeat({
    required this.seat,
    required this.kind,
    this.playerId,
    this.name,
    required this.ready,
    required this.connected,
    required this.botControlled,
    required this.away,
    required this.leftMatch,
    this.wins,
  });
  final int seat;
  final SeatKind kind;

  /// Poker rooms: matches this player has won in the room (null for 29).
  final int? wins;

  /// Room-scoped player id (used by `kick`).
  final String? playerId;
  final String? name;
  final bool ready;
  final bool connected;

  /// `control == "bot"`: a bot plays this seat (a bot seat, or a human seat
  /// taken over after a timeout / disconnect).
  final bool botControlled;
  final bool away;
  final bool leftMatch;

  bool get isEmpty => kind == SeatKind.empty;
  bool get isHuman => kind == SeatKind.human;
  bool get isBot => kind == SeatKind.bot;

  Map<String, Object?> toJson() => {
    'seat': seat,
    'kind': kind.name,
    if (playerId != null) 'playerId': playerId,
    if (name != null) 'name': name,
    'ready': ready,
    'connected': connected,
    'control': botControlled ? 'bot' : 'human',
    'away': away,
    'leftMatch': leftMatch,
    if (wins != null) 'wins': wins,
  };

  factory RoomSeat.fromJson(Map<String, Object?> j) => RoomSeat(
    wins: j['wins'] as int?,
    seat: j['seat'] as int,
    kind: switch (j['kind']) {
      'human' => SeatKind.human,
      'bot' => SeatKind.bot,
      _ => SeatKind.empty,
    },
    playerId: j['playerId'] as String?,
    name: j['name'] as String?,
    ready: j['ready'] as bool? ?? false,
    connected: j['connected'] as bool? ?? false,
    botControlled: j['control'] == 'bot',
    away: j['away'] as bool? ?? false,
    leftMatch: j['leftMatch'] as bool? ?? false,
  );
}

/// Room status (`lobby` also after a match ends, until a rematch starts).
enum RoomStatus { lobby, playing, closed }

/// The `room` message: lobby and seat state, sent on every change.
class RoomSnapshot {
  const RoomSnapshot({
    required this.roomId,
    required this.code,
    required this.status,
    required this.hostPlayerId,
    required this.botDifficulty,
    required this.youPlayerId,
    required this.youSeat,
    required this.seats,
    required this.teamWins,
    required this.matchNo,
    this.expiresAt,
    this.idleClosesAt,
    this.game = OnlineGame.twentyNine,
    this.seatCount = 4,
  });
  final String roomId;

  /// 29 or poker (`room.game`; 29 from older servers).
  final OnlineGame game;

  /// Number of seats ([seats] has this many): 4 for 29, 2–10 for poker.
  final int seatCount;

  bool get isPoker => game == OnlineGame.poker;

  /// 6-digit join code.
  final String code;
  final RoomStatus status;
  final String? hostPlayerId;
  final BotDifficulty botDifficulty;
  final String? youPlayerId;
  final int? youSeat;

  /// [seatCount] seats (4 for 29), index = seat.
  final List<RoomSeat> seats;
  final List<int> teamWins;
  final int matchNo;

  /// Server epoch ms when the room closes for age (`roomClosed{expired}`),
  /// or null (older server).
  final int? expiresAt;

  /// Server epoch ms when this post-match lobby closes as idle unless
  /// someone acts (each change pushes it back), else null.
  final int? idleClosesAt;

  /// The earliest of [expiresAt] / [idleClosesAt] (server epoch ms), or
  /// null. See `OnlineRoomState.roomClosesAtLocal`.
  int? get closesAt {
    final a = expiresAt, b = idleClosesAt;
    if (a == null) return b;
    if (b == null) return a;
    return a < b ? a : b;
  }

  /// Why the room would close at [closesAt]: `idle` or `expired`.
  String? get closesBecause => closesAt == null
      ? null
      : (idleClosesAt != null && closesAt == idleClosesAt ? 'idle' : 'expired');

  bool get isHost => youPlayerId != null && youPlayerId == hostPlayerId;

  /// Seat of the host, if seated.
  int? get hostSeat {
    for (final s in seats) {
      if (s.playerId != null && s.playerId == hostPlayerId) return s.seat;
    }
    return null;
  }

  int get humanCount => seats.where((s) => s.isHuman).length;

  Map<String, Object?> toJson() => {
    'roomId': roomId,
    'code': code,
    'game': game.wire,
    'seatCount': seatCount,
    'status': status.name,
    'hostPlayerId': hostPlayerId,
    'botDifficulty': botDifficulty.name,
    'you': {'playerId': youPlayerId, 'seat': youSeat},
    'seats': [for (final s in seats) s.toJson()],
    'teamWins': teamWins,
    'matchNo': matchNo,
    if (expiresAt != null) 'expiresAt': expiresAt,
    if (idleClosesAt != null) 'idleClosesAt': idleClosesAt,
  };

  factory RoomSnapshot.fromJson(Map<String, Object?> j) {
    final you = (j['you'] as Map?)?.cast<String, Object?>() ?? const {};
    return RoomSnapshot(
      roomId: j['roomId'] as String,
      code: j['code'] as String,
      status: switch (j['status']) {
        'playing' => RoomStatus.playing,
        'closed' => RoomStatus.closed,
        _ => RoomStatus.lobby,
      },
      hostPlayerId: j['hostPlayerId'] as String?,
      botDifficulty: BotDifficulty.fromWire(j['botDifficulty']),
      youPlayerId: you['playerId'] as String?,
      youSeat: you['seat'] as int?,
      seats: [for (final s in _objs(j['seats'])) RoomSeat.fromJson(s)],
      teamWins: [
        for (final w in (j['teamWins'] as List? ?? const [])) w as int,
      ],
      matchNo: j['matchNo'] as int? ?? 0,
      expiresAt: j['expiresAt'] as int?,
      idleClosesAt: j['idleClosesAt'] as int?,
      game: OnlineGame.fromWire(j['game']),
      seatCount: j['seatCount'] as int? ?? 4,
    );
  }
}

class RoomMsg extends ServerMessage {
  const RoomMsg({super.re, required this.room});
  final RoomSnapshot room;
  @override
  String get t => 'room';
  @override
  Map<String, Object?> body() => room.toJson();
}

/// Per-seat control / connection summary inside `state`.
class SeatStatus {
  const SeatStatus({
    required this.seat,
    required this.botControlled,
    required this.connected,
    required this.away,
  });
  final int seat;
  final bool botControlled;
  final bool connected;
  final bool away;

  Map<String, Object?> toJson() => {
    'seat': seat,
    'control': botControlled ? 'bot' : 'human',
    'connected': connected,
    'away': away,
  };

  factory SeatStatus.fromJson(Map<String, Object?> j) => SeatStatus(
    seat: j['seat'] as int,
    botControlled: j['control'] == 'bot',
    connected: j['connected'] as bool? ?? false,
    away: j['away'] as bool? ?? false,
  );
}

/// The poker counterpart of [StateMsg] (`pokerState`, poker rooms only):
/// this seat's own [PokerSeatView] (own hole cards; others only once shown
/// at a showdown, inside the hand results) and what it may do now.
class PokerStateMsg extends ServerMessage {
  const PokerStateMsg({
    super.re,
    required this.roomId,
    required this.stateVersion,
    required this.view,
    required this.legal,
    this.turnSeat,
    this.turnDeadline,
    this.turnLimitMs,
    this.pauseUntil,
    this.handAck,
    required this.serverNow,
    required this.seats,
  });
  final String roomId;
  final int stateVersion;
  final PokerSeatView view;

  /// What this seat may do now; [PokerLegalActions.none] unless it is its
  /// turn and it is human-controlled. Use this, not `view.legal`.
  final PokerLegalActions legal;
  final int? turnSeat;

  /// Server epoch ms when the human on turn is checked/folded for.
  final int? turnDeadline;
  final int? turnLimitMs;

  /// The pause after a hand ends at this server epoch ms (or earlier, when
  /// every connected human acks).
  final int? pauseUntil;
  final HandAckStatus? handAck;
  final int serverNow;
  final List<SeatStatus> seats;

  @override
  String get t => 'pokerState';
  @override
  Map<String, Object?> body() => {
    'roomId': roomId,
    'stateVersion': stateVersion,
    'view': view.toJson(),
    'legal': legal.toJson(),
    'turnSeat': turnSeat,
    'turnDeadline': turnDeadline,
    if (turnLimitMs != null) 'turnLimitMs': turnLimitMs,
    'pauseUntil': pauseUntil,
    if (handAck != null) 'handAck': handAck!.toJson(),
    'serverNow': serverNow,
    'seats': [for (final s in seats) s.toJson()],
  };

  factory PokerStateMsg.fromJson(Map<String, Object?> j) => PokerStateMsg(
    re: j['re'] as String?,
    roomId: j['roomId'] as String,
    stateVersion: j['stateVersion'] as int,
    view: PokerSeatView.fromJson((j['view'] as Map).cast<String, Object?>()),
    legal: PokerLegalActions.fromJson(
      (j['legal'] as Map).cast<String, Object?>(),
    ),
    turnSeat: j['turnSeat'] as int?,
    turnDeadline: j['turnDeadline'] as int?,
    turnLimitMs: j['turnLimitMs'] as int?,
    pauseUntil: j['pauseUntil'] as int?,
    handAck: j['handAck'] is Map
        ? HandAckStatus.fromJson((j['handAck'] as Map).cast<String, Object?>())
        : null,
    serverNow: j['serverNow'] as int,
    seats: [for (final s in _objs(j['seats'])) SeatStatus.fromJson(s)],
  );
}

/// Skip votes (RULES.md §10 online).
class SkipStatus {
  const SkipStatus({required this.votes, required this.needed});
  final List<int> votes;

  /// The seats whose acceptance is required (connected, human-controlled).
  final List<int> needed;

  /// Accepted seats among [needed] ("Skip 1/2").
  int get count => votes.where(needed.contains).length;

  /// Every needed seat accepted: the server is playing the hand out.
  bool get running => needed.isNotEmpty && needed.every(votes.contains);
  Map<String, Object?> toJson() => {'votes': votes, 'needed': needed};
  factory SkipStatus.fromJson(Map<String, Object?> j) => SkipStatus(
    votes: [for (final v in (j['votes'] as List? ?? const [])) v as int],
    needed: [for (final v in (j['needed'] as List? ?? const [])) v as int],
  );
}

/// `state.handAck`: who has acknowledged the result of hand [hand] during
/// the hand-end pause ("Ready 2/4"). [acked] ⊆ [needed] (connected humans).
class HandAckStatus {
  const HandAckStatus({
    required this.hand,
    required this.acked,
    required this.needed,
  });
  final int hand;
  final List<int> acked;
  final List<int> needed;
  Map<String, Object?> toJson() => {
    'hand': hand,
    'acked': acked,
    'needed': needed,
  };
  factory HandAckStatus.fromJson(Map<String, Object?> j) => HandAckStatus(
    hand: j['hand'] as int,
    acked: [for (final v in (j['acked'] as List? ?? const [])) v as int],
    needed: [for (final v in (j['needed'] as List? ?? const [])) v as int],
  );
}

/// A public event (server.md §4.6), e.g. `cardPlayed{seat, card}`.
class RoomEvent {
  const RoomEvent(this.v, this.kind, [this.fields = const {}]);

  /// The state version this event produced.
  final int v;

  /// One of [RoomEventKind].
  final String kind;
  final Map<String, Object?> fields;

  int? get seat => fields['seat'] as int?;

  /// The card of a `cardPlayed` / `trumpRevealed` event.
  Card? get card =>
      fields['card'] is String ? Card.parse(fields['card'] as String) : null;

  Map<String, Object?> toJson() => {'v': v, 'kind': kind, ...fields};

  factory RoomEvent.fromJson(Map<String, Object?> j) => RoomEvent(
    j['v'] as int,
    j['kind'] as String,
    Map.of(j)
      ..remove('v')
      ..remove('kind'),
  );

  @override
  String toString() => 'RoomEvent(${toJson()})';
}

abstract final class RoomEventKind {
  static const bid = 'bid';
  static const pass = 'pass';
  static const trumpChosen = 'trumpChosen';
  static const double_ = 'double';
  static const noDouble = 'noDouble';
  static const redouble = 'redouble';
  static const noRedouble = 'noRedouble';
  static const cardPlayed = 'cardPlayed';
  static const trickWon = 'trickWon';
  static const trumpRevealed = 'trumpRevealed';
  static const pairClaimed = 'pairClaimed';
  static const handEnded = 'handEnded';
  static const matchEnded = 'matchEnded';
  static const seatBot = 'seatBot';
  static const seatReclaimed = 'seatReclaimed';
  static const playerLeft = 'playerLeft';
  static const hostChanged = 'hostChanged';
  static const disconnected = 'disconnected';
  static const reconnected = 'reconnected';
}

/// One seat's view of the match after version [stateVersion].
class StateMsg extends ServerMessage {
  const StateMsg({
    super.re,
    required this.roomId,
    required this.stateVersion,
    required this.view,
    required this.legal,
    this.turnSeat,
    this.turnDeadline,
    this.pauseUntil,
    required this.serverNow,
    required this.canSkip,
    this.skip,
    this.turnLimitMs,
    this.handAck,
    required this.seats,
    required this.events,
  });
  final String roomId;
  final int stateVersion;

  /// This client's own view: the only game state it ever receives.
  final SeatView view;

  /// Empty unless it is this client's turn and its seat is human-controlled.
  final List<Move> legal;
  final int? turnSeat;

  /// Server epoch ms when the turn timer fires (humans only).
  final int? turnDeadline;
  final int? pauseUntil;
  final int serverNow;
  final bool canSkip;
  final SkipStatus? skip;

  /// The full turn length (ms) that [turnDeadline] ends; set with it (null
  /// from older servers).
  final int? turnLimitMs;

  /// Hand-end pause acks; set while [pauseUntil] is (newer servers).
  final HandAckStatus? handAck;
  final List<SeatStatus> seats;

  /// Events of the action that produced [stateVersion]; empty on a resync.
  final List<RoomEvent> events;

  @override
  String get t => 'state';
  @override
  Map<String, Object?> body() => {
    'roomId': roomId,
    'stateVersion': stateVersion,
    'view': view.toJson(),
    'legal': [for (final m in legal) m.toJson()],
    'turnSeat': turnSeat,
    'turnDeadline': turnDeadline,
    'pauseUntil': pauseUntil,
    'serverNow': serverNow,
    'canSkip': canSkip,
    if (skip != null) 'skip': skip!.toJson(),
    if (turnLimitMs != null) 'turnLimitMs': turnLimitMs,
    if (handAck != null) 'handAck': handAck!.toJson(),
    'seats': [for (final s in seats) s.toJson()],
    'events': [for (final e in events) e.toJson()],
  };
}

class ActionResultMsg extends ServerMessage {
  const ActionResultMsg({
    super.re,
    required this.actionId,
    required this.accepted,
    this.duplicate = false,
    this.code,
    required this.stateVersion,
    this.retryable = false,
  });
  final String actionId;
  final bool accepted;
  final bool duplicate;
  final ErrorCode? code;

  /// The room's current version.
  final int stateVersion;
  final bool retryable;
  @override
  String get t => 'actionResult';
  @override
  Map<String, Object?> body() => {
    'actionId': actionId,
    'accepted': accepted,
    'duplicate': duplicate,
    if (code != null) 'code': code!.wire,
    'stateVersion': stateVersion,
    if (retryable) 'retryable': true,
  };
}

class ErrorMsg extends ServerMessage {
  const ErrorMsg({
    super.re,
    required this.code,
    required this.message,
    this.retryable = false,
    this.retryAfterMs,
    this.minAppVersion,
    this.roomId,
  });
  final ErrorCode code;

  /// English, for logs only. Show `friendlyError(code)` to users.
  final String message;
  final bool retryable;
  final int? retryAfterMs;
  final String? minAppVersion;

  /// Set for `already_in_room`.
  final String? roomId;
  @override
  String get t => 'error';
  @override
  Map<String, Object?> body() => {
    'code': code.wire,
    'message': message,
    'retryable': retryable,
    if (retryAfterMs != null) 'retryAfterMs': retryAfterMs,
    if (minAppVersion != null) 'minAppVersion': minAppVersion,
    if (roomId != null) 'roomId': roomId,
  };
}

class PongMsg extends ServerMessage {
  const PongMsg({super.re, required this.ts, required this.serverNow});
  final int ts;
  final int serverNow;
  @override
  String get t => 'pong';
  @override
  Map<String, Object?> body() => {'ts': ts, 'serverNow': serverNow};
}

/// The host moved to another player (sent just before the `room` that
/// shows it). [reason]: `left` or `disconnected`.
class HostChangedMsg extends ServerMessage {
  const HostChangedMsg({
    required this.playerId,
    required this.name,
    required this.previousPlayerId,
    required this.previousName,
    required this.reason,
  });
  final String? playerId;
  final String? name;
  final String? previousPlayerId;
  final String? previousName;
  final String reason;
  @override
  String get t => 'hostChanged';
  @override
  Map<String, Object?> body() => {
    'playerId': playerId,
    'name': name,
    'previousPlayerId': previousPlayerId,
    'previousName': previousName,
    'reason': reason,
  };
}

class KickedMsg extends ServerMessage {
  const KickedMsg();
  @override
  String get t => 'kicked';
  @override
  Map<String, Object?> body() => const {};
}

class LeftMsg extends ServerMessage {
  const LeftMsg({super.re});
  @override
  String get t => 'left';
  @override
  Map<String, Object?> body() => const {};
}

/// Reasons: `idle`, `expired`, `hostClosed`, `empty`.
class RoomClosedMsg extends ServerMessage {
  const RoomClosedMsg({required this.reason});
  final String reason;
  @override
  String get t => 'roomClosed';
  @override
  Map<String, Object?> body() => {'reason': reason};
}

class ServerRestartingMsg extends ServerMessage {
  const ServerRestartingMsg({required this.retryAfterMs});
  final int retryAfterMs;
  @override
  String get t => 'serverRestarting';
  @override
  Map<String, Object?> body() => {'retryAfterMs': retryAfterMs};
}

// ===================================================================
// Friendly text (docs/friends/app.md §6)
// ===================================================================

/// The text to show a user for [code]. [roomCode] fills "No room with code
/// …" when known.
String friendlyError(ErrorCode code, {String? roomCode}) => switch (code) {
  ErrorCode.roomNotFound =>
    roomCode == null
        ? 'No room with that code. Check the code.'
        : 'No room with code $roomCode. Check the code.',
  ErrorCode.roomFull => 'This room is full.',
  ErrorCode.roomInProgress => 'This game has already started.',
  ErrorCode.alreadyInRoom => 'You are already in another room.',
  ErrorCode.notHost => 'Only the host can do that.',
  ErrorCode.notInRoom => 'You are not in this room any more.',
  ErrorCode.seatTaken => 'That seat is taken.',
  ErrorCode.notReady => 'Everyone must be ready and connected to start.',
  ErrorCode.staleVersion => 'The table changed. Try again.',
  ErrorCode.notYourTurn => 'It is not your turn.',
  ErrorCode.illegalMove => 'That move is not allowed.',
  ErrorCode.matchOver => 'The match is over.',
  ErrorCode.seatBotControlled =>
    'A bot is playing for you. Tap "I\'m back" to take over.',
  ErrorCode.upgradeRequired => 'Update the app to play online.',
  ErrorCode.unauthenticated ||
  ErrorCode.tokenExpired => 'Sign-in problem. Try again.',
  ErrorCode.rateLimited => 'Too fast. Wait a moment and try again.',
  ErrorCode.serverFull => 'The server is busy. Try again in a minute.',
  ErrorCode.roomMoved ||
  ErrorCode.roomBusy ||
  ErrorCode.storageUnavailable ||
  ErrorCode.internal => 'Something went wrong on the server. Try again.',
  ErrorCode.badRequest ||
  ErrorCode.unknown => 'Something went wrong. Try again.',
};

/// Text for a `roomClosed` reason.
String friendlyRoomClosed(String reason) => switch (reason) {
  'idle' => 'This room has closed (inactive).',
  'expired' => 'This room has closed (expired).',
  'hostClosed' => 'The host closed this room.',
  _ => 'This room has closed.',
};
