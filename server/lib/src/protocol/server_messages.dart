/// Server → client messages of protocol v1 (server.md §4.3).
///
/// Privacy by construction (§4.4): no [ServerMsg] can hold a `MatchState`.
/// The only game data type is [SeatView] (one seat's view) and [Move]s.
library;

import 'package:engine_29/engine_29.dart';
import 'package:poker_engine/poker_engine.dart'
    show PokerLegalActions, PokerSeatView;

import 'errors.dart';
import 'events.dart';

sealed class ServerMsg {
  const ServerMsg({this.re});

  /// Echo of the request's `rid` (direct replies only).
  final String? re;

  String get t;
  Map<String, Object?> body();

  Map<String, Object?> toJson() => {
        't': t,
        if (re != null) 're': re,
        ...body(),
      };

  /// Parses a server message (used by test clients and the S2 harness).
  /// Returns null for an unknown `t` (clients ignore those, app.md §4.4).
  static ServerMsg? fromJson(Map<String, Object?> j) {
    final re = j['re'] as String?;
    List<Map<String, Object?>> objs(Object? v) => [
          for (final e in (v as List? ?? const []))
            (e as Map).cast<String, Object?>()
        ];
    return switch (j['t']) {
      'welcome' => Welcome(
          re: re,
          uid: j['uid'] as String,
          name: j['name'] as String,
          serverNow: j['serverNow'] as int,
          protocol: j['protocol'] as int,
          roomId: j['roomId'] as String?,
        ),
      'room' => RoomMsg(re: re, info: RoomInfo.fromJson(j)),
      'state' => StateMsg(
          re: re,
          roomId: j['roomId'] as String,
          stateVersion: j['stateVersion'] as int,
          view: SeatView.fromJson((j['view'] as Map).cast<String, Object?>()),
          legal: [for (final m in objs(j['legal'])) Move.fromJson(m)],
          turnSeat: j['turnSeat'] as int?,
          turnDeadline: j['turnDeadline'] as int?,
          pauseUntil: j['pauseUntil'] as int?,
          serverNow: j['serverNow'] as int,
          canSkip: j['canSkip'] as bool,
          skip: (j['skip'] as Map?)?.cast<String, Object?>(),
          turnLimitMs: j['turnLimitMs'] as int?,
          handAck: j['handAck'] == null
              ? null
              : HandAckStatus.fromJson(
                  (j['handAck'] as Map).cast<String, Object?>()),
          seats: [for (final s in objs(j['seats'])) SeatStatus.fromJson(s)],
          events: [for (final e in objs(j['events'])) PublicEvent.fromJson(e)],
        ),
      'pokerState' => PokerStateMsg.fromJson(j),
      'actionResult' => ActionResult(
          re: re,
          actionId: j['actionId'] as String,
          accepted: j['accepted'] as bool,
          duplicate: j['duplicate'] as bool,
          code: j['code'] == null
              ? null
              : ErrorCode.fromWire(j['code'] as String),
          stateVersion: j['stateVersion'] as int,
          retryable: j['retryable'] as bool? ?? false,
        ),
      'error' => ErrorMsg(
          re: re,
          code: ErrorCode.fromWire(j['code'] as String),
          message: j['message'] as String,
          retryable: j['retryable'] as bool,
          retryAfterMs: j['retryAfterMs'] as int?,
          minAppVersion: j['minAppVersion'] as String?,
          roomId: j['roomId'] as String?,
        ),
      'pong' =>
        Pong(re: re, ts: j['ts'] as int, serverNow: j['serverNow'] as int),
      'hostChanged' => HostChanged(
          playerId: j['playerId'] as String?,
          name: j['name'] as String?,
          previousPlayerId: j['previousPlayerId'] as String?,
          previousName: j['previousName'] as String?,
          reason: j['reason'] as String,
        ),
      'kicked' => const Kicked(),
      'left' => Left(re: re),
      'roomClosed' => RoomClosed(reason: j['reason'] as String),
      'serverRestarting' =>
        ServerRestarting(retryAfterMs: j['retryAfterMs'] as int),
      _ => null,
    };
  }
}

class Welcome extends ServerMsg {
  const Welcome({
    super.re,
    required this.uid,
    required this.name,
    required this.serverNow,
    this.protocol = 1,
    this.roomId,
  });

  /// The recipient's own uid (never another player's).
  final String uid;
  final String name;
  final int serverNow;
  final int protocol;

  /// Set when the uid has an open room it can resume.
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

/// One seat as shown in the lobby / room message. Never carries a uid.
class SeatInfoView {
  const SeatInfoView({
    required this.seat,
    required this.kind,
    this.playerId,
    this.name,
    required this.ready,
    required this.connected,
    required this.control,
    required this.away,
    required this.leftMatch,
    this.wins,
  });
  final int seat;

  /// Poker rooms only: matches this seat's player has won in the room
  /// (moves with the player on `sit` / `swap`). Absent for 29.
  final int? wins;

  /// `empty` / `human` / `bot`.
  final String kind;
  final String? playerId;
  final String? name;
  final bool ready;
  final bool connected;

  /// `human` / `bot`.
  final String control;
  final bool away;
  final bool leftMatch;

  Map<String, Object?> toJson() => {
        'seat': seat,
        'kind': kind,
        if (playerId != null) 'playerId': playerId,
        if (name != null) 'name': name,
        'ready': ready,
        'connected': connected,
        'control': control,
        'away': away,
        'leftMatch': leftMatch,
        if (wins != null) 'wins': wins,
      };

  factory SeatInfoView.fromJson(Map<String, Object?> j) => SeatInfoView(
        wins: j['wins'] as int?,
        seat: j['seat'] as int,
        kind: j['kind'] as String,
        playerId: j['playerId'] as String?,
        name: j['name'] as String?,
        ready: j['ready'] as bool,
        connected: j['connected'] as bool,
        control: j['control'] as String,
        away: j['away'] as bool,
        leftMatch: j['leftMatch'] as bool,
      );
}

class RoomInfo {
  const RoomInfo({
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
    this.game = '29',
    this.seatCount = 4,
  });
  final String roomId;
  final String code;

  /// `"29"` or `"poker"` (always sent; older clients ignore it).
  final String game;

  /// Number of seats: 4 for 29, `PokerConfig.minSeats..maxSeats` for poker.
  /// `seats` has exactly this many entries.
  final int seatCount;

  /// `lobby` / `playing` / `closed`.
  final String status;
  final String? hostPlayerId;

  /// `easy` / `hard`.
  final String botDifficulty;
  final String? youPlayerId;
  final int? youSeat;
  final List<SeatInfoView> seats;
  final List<int> teamWins;
  final int matchNo;

  /// Epoch ms when the room closes as `expired` (created + `roomMaxAge`).
  /// Optional: absent from older servers.
  final int? expiresAt;

  /// Epoch ms when a post-match lobby closes as `idle` unless something
  /// changes (last commit + `postMatchIdleClose`); null otherwise.
  final int? idleClosesAt;

  Map<String, Object?> toJson() => {
        'roomId': roomId,
        'code': code,
        'game': game,
        'seatCount': seatCount,
        'status': status,
        'hostPlayerId': hostPlayerId,
        'botDifficulty': botDifficulty,
        'you': {'playerId': youPlayerId, 'seat': youSeat},
        'seats': [for (final s in seats) s.toJson()],
        'teamWins': teamWins,
        'matchNo': matchNo,
        if (expiresAt != null) 'expiresAt': expiresAt,
        if (idleClosesAt != null) 'idleClosesAt': idleClosesAt,
      };

  factory RoomInfo.fromJson(Map<String, Object?> j) {
    final you = (j['you'] as Map).cast<String, Object?>();
    return RoomInfo(
      roomId: j['roomId'] as String,
      code: j['code'] as String,
      status: j['status'] as String,
      hostPlayerId: j['hostPlayerId'] as String?,
      botDifficulty: j['botDifficulty'] as String,
      youPlayerId: you['playerId'] as String?,
      youSeat: you['seat'] as int?,
      seats: [
        for (final s in j['seats'] as List)
          SeatInfoView.fromJson((s as Map).cast<String, Object?>())
      ],
      teamWins: (j['teamWins'] as List).cast<int>(),
      matchNo: j['matchNo'] as int,
      expiresAt: j['expiresAt'] as int?,
      idleClosesAt: j['idleClosesAt'] as int?,
      game: j['game'] as String? ?? '29',
      seatCount: j['seatCount'] as int? ?? 4,
    );
  }
}

class RoomMsg extends ServerMsg {
  const RoomMsg({super.re, required this.info});
  final RoomInfo info;
  @override
  String get t => 'room';
  @override
  Map<String, Object?> body() => info.toJson();
}

/// Per-seat control/connection summary inside `state`.
class SeatStatus {
  const SeatStatus({
    required this.seat,
    required this.control,
    required this.connected,
    required this.away,
  });
  final int seat;
  final String control;
  final bool connected;
  final bool away;
  Map<String, Object?> toJson() =>
      {'seat': seat, 'control': control, 'connected': connected, 'away': away};
  factory SeatStatus.fromJson(Map<String, Object?> j) => SeatStatus(
        seat: j['seat'] as int,
        control: j['control'] as String,
        connected: j['connected'] as bool,
        away: j['away'] as bool,
      );
}

class StateMsg extends ServerMsg {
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

  /// The recipient's own view — the only game state a client ever gets.
  final SeatView view;

  /// Empty unless it is the recipient's turn and its seat is human-controlled.
  final List<Move> legal;
  final int? turnSeat;
  final int? turnDeadline;
  final int? pauseUntil;
  final int serverNow;
  final bool canSkip;

  /// `{votes:[seat], needed:[seat]}` (S3, Skip online).
  final Map<String, Object?>? skip;

  /// The full length (ms) of the turn that [turnDeadline] ends, so a client
  /// can draw the remaining fraction. Set exactly when [turnDeadline] is.
  final int? turnLimitMs;

  /// Hand-end pause acknowledgements; set exactly while [pauseUntil] is.
  final HandAckStatus? handAck;
  final List<SeatStatus> seats;

  /// Events produced by the action that led to [stateVersion]; empty on a
  /// resync.
  final List<PublicEvent> events;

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
        if (skip != null) 'skip': skip,
        if (turnLimitMs != null) 'turnLimitMs': turnLimitMs,
        if (handAck != null) 'handAck': handAck!.toJson(),
        'seats': [for (final s in seats) s.toJson()],
        'events': [for (final e in events) e.toJson()],
      };
}

/// The poker counterpart of [StateMsg] (`t: "pokerState"`, poker rooms
/// only). Carries only the recipient's own [PokerSeatView]: its own hole
/// cards, and other seats' cards only once shown at a showdown (inside the
/// hand results).
class PokerStateMsg extends ServerMsg {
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

  /// The recipient's own view (`PokerSeatView.toJson`).
  final PokerSeatView view;

  /// What the recipient may do now. `PokerLegalActions.none` (empty) unless
  /// it is the recipient's turn, the room is playing and its seat is
  /// human-controlled. Use this, not `view.legal`.
  final PokerLegalActions legal;
  final int? turnSeat;

  /// Server epoch ms when the human on turn times out (then the server
  /// checks or folds for them); with [turnLimitMs], the full turn length.
  final int? turnDeadline;
  final int? turnLimitMs;

  /// The pause after a hand (results on screen) ends at this server epoch
  /// ms, or earlier when every connected human sent `handAck`.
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

  factory PokerStateMsg.fromJson(Map<String, Object?> j) {
    Map<String, Object?> obj(Object? v) => (v as Map).cast<String, Object?>();
    return PokerStateMsg(
      re: j['re'] as String?,
      roomId: j['roomId'] as String,
      stateVersion: j['stateVersion'] as int,
      view: PokerSeatView.fromJson(obj(j['view'])),
      legal: PokerLegalActions.fromJson(obj(j['legal'])),
      turnSeat: j['turnSeat'] as int?,
      turnDeadline: j['turnDeadline'] as int?,
      turnLimitMs: j['turnLimitMs'] as int?,
      pauseUntil: j['pauseUntil'] as int?,
      handAck: j['handAck'] == null
          ? null
          : HandAckStatus.fromJson(obj(j['handAck'])),
      serverNow: j['serverNow'] as int,
      seats: [
        for (final s in (j['seats'] as List? ?? const []))
          SeatStatus.fromJson(obj(s))
      ],
    );
  }
}

/// `state.handAck`: who has acknowledged the result of hand [hand]
/// ("Ready 2/4"). [needed] are the seats the pause waits for (connected
/// humans); [acked] ⊆ [needed]. Both sorted.
class HandAckStatus {
  const HandAckStatus({
    required this.hand,
    required this.acked,
    required this.needed,
  });
  final int hand;
  final List<int> acked;
  final List<int> needed;
  Map<String, Object?> toJson() =>
      {'hand': hand, 'acked': acked, 'needed': needed};
  factory HandAckStatus.fromJson(Map<String, Object?> j) => HandAckStatus(
        hand: j['hand'] as int,
        acked: (j['acked'] as List).cast<int>(),
        needed: (j['needed'] as List).cast<int>(),
      );
}

class ActionResult extends ServerMsg {
  const ActionResult({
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

  ActionResult asDuplicate({String? re, required int stateVersion}) =>
      ActionResult(
        re: re,
        actionId: actionId,
        accepted: accepted,
        duplicate: true,
        code: code,
        stateVersion: stateVersion,
        retryable: retryable,
      );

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

class ErrorMsg extends ServerMsg {
  ErrorMsg({
    super.re,
    required this.code,
    required this.message,
    bool? retryable,
    this.retryAfterMs,
    this.minAppVersion,
    this.roomId,
  }) : retryable = retryable ?? code.retryable;

  factory ErrorMsg.from(ProtocolException e, {String? re}) =>
      ErrorMsg(re: re, code: e.code, message: e.message, roomId: e.roomId);

  final ErrorCode code;
  final String message;
  final bool retryable;
  final int? retryAfterMs;
  final String? minAppVersion;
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

class Pong extends ServerMsg {
  const Pong({super.re, required this.ts, required this.serverNow});
  final int ts;
  final int serverNow;
  @override
  String get t => 'pong';
  @override
  Map<String, Object?> body() => {'ts': ts, 'serverNow': serverNow};
}

/// The host moved to another player, sent to everyone in the room just
/// before the `room` message that shows it. [reason]: `left` (the host
/// left) or `disconnected` (the host was offline too long in the lobby).
/// Players are named by `playerId` + display name (never a uid).
class HostChanged extends ServerMsg {
  const HostChanged({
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

class Kicked extends ServerMsg {
  const Kicked();
  @override
  String get t => 'kicked';
  @override
  Map<String, Object?> body() => const {};
}

class Left extends ServerMsg {
  const Left({super.re});
  @override
  String get t => 'left';
  @override
  Map<String, Object?> body() => const {};
}

/// Reasons: `idle`, `expired`, `hostClosed`, `empty`.
class RoomClosed extends ServerMsg {
  const RoomClosed({required this.reason});
  final String reason;
  @override
  String get t => 'roomClosed';
  @override
  Map<String, Object?> body() => {'reason': reason};
}

class ServerRestarting extends ServerMsg {
  const ServerRestarting({required this.retryAfterMs});
  final int retryAfterMs;
  @override
  String get t => 'serverRestarting';
  @override
  Map<String, Object?> body() => {'retryAfterMs': retryAfterMs};
}
