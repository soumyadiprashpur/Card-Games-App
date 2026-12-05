/// Client → server messages of protocol v1 (server.md §4.2), with strict
/// parsing (§8.3). Unknown fields are ignored; anything malformed throws a
/// [ProtocolException] with [ErrorCode.badRequest].
///
/// Note: no message carries a seat for *who* acts. The acting seat always
/// comes from the authenticated connection (server.md §3.3 step 1).
library;

import 'package:engine_29/engine_29.dart';
import 'package:poker_engine/poker_engine.dart' show PokerConfig, PokerMove;

import 'errors.dart';
import 'validation.dart';

enum BotDifficulty { easy, hard }

/// The game a room plays. Wire names: `"29"` and `"poker"`.
enum GameKind {
  twentyNine('29'),
  poker('poker');

  const GameKind(this.wire);
  final String wire;

  static GameKind fromWire(String w) => switch (w) {
        '29' => twentyNine,
        'poker' => poker,
        _ => throw FormatException('Unknown game: $w'),
      };
}

/// Seats of a new poker room when `createRoom` gives none.
const int defaultPokerSeats = 6;

BotDifficulty _difficulty(Fields f, String k) => switch (f.str(k, max: 8)) {
      'easy' => BotDifficulty.easy,
      'hard' => BotDifficulty.hard,
      _ => bad('Field "$k" must be "easy" or "hard".'),
    };

sealed class ClientMsg {
  const ClientMsg({this.rid});

  /// Client request id (≤ 36 chars), echoed as `re` in the direct reply.
  final String? rid;

  String get t;

  Map<String, Object?> body();

  Map<String, Object?> toJson() => {
        't': t,
        if (rid != null) 'rid': rid,
        ...body(),
      };

  /// Parses a decoded JSON object. Throws [ProtocolException].
  /// [maxSeat] is the highest seat index accepted in `sit`, `swap` and
  /// `joinRoom` (default: 29's 3). The server session passes
  /// `maxSeatIndex` (poker rooms have up to 10 seats); the room then
  /// rejects a seat it does not have.
  static ClientMsg fromJson(Object? json, {int maxSeat = defaultMaxSeat}) {
    if (json is! Map) bad('A message must be a JSON object.');
    final f = Fields(json.cast<String, Object?>());
    final t = f.str('t', min: 1, max: 32);
    final rid = f.optStr('rid', min: 1, max: maxRidLength);
    return switch (t) {
      'hello' => Hello(
          rid: rid,
          protocol: f.integer('protocol', min: 0, max: 1000),
          token: f.str('token', min: 1, max: 8192),
          appVersion: f.str('appVersion', min: 1, max: 32),
          name: f.str('name', max: 64),
          roomId: f.optStr('roomId', pattern: roomIdPattern),
          lastVersion: f.optInt('lastVersion', min: 0, max: maxExpectedVersion),
          games: _games(f),
        ),
      'createRoom' => _createRoom(f, rid),
      'joinRoom' => JoinRoom(
          rid: rid,
          code: f.str('code', pattern: roomCodePattern),
          seat: f.optSeat('seat', max: maxSeat),
        ),
      'sit' => Sit(rid: rid, seat: f.seat('seat', max: maxSeat)),
      'swap' => Swap(
          rid: rid, a: f.seat('a', max: maxSeat), b: f.seat('b', max: maxSeat)),
      'setSeats' => SetSeats(
          rid: rid,
          seats: f.integer('seats',
              min: PokerConfig.minSeats, max: PokerConfig.maxSeats)),
      'pokerAction' => PokerActionMsg(
          rid: rid,
          actionId: f.str('actionId', pattern: actionIdPattern),
          expectedVersion:
              f.integer('expectedVersion', min: 0, max: maxExpectedVersion),
          move: _pokerMove(f.object('move')),
        ),
      'kick' =>
        Kick(rid: rid, playerId: f.str('playerId', pattern: playerIdPattern)),
      'setBots' =>
        SetBots(rid: rid, botDifficulty: _difficulty(f, 'botDifficulty')),
      'ready' => Ready(rid: rid, ready: f.boolean('ready')),
      'start' =>
        Start(rid: rid, botForAbsent: f.optBool('botForAbsent') ?? false),
      'action' => ActionMsg(
          rid: rid,
          actionId: f.str('actionId', pattern: actionIdPattern),
          expectedVersion:
              f.integer('expectedVersion', min: 0, max: maxExpectedVersion),
          move: _move(f.object('move')),
        ),
      'handAck' => HandAck(
          rid: rid, handNumber: f.integer('handNumber', min: 1, max: 100000)),
      'reclaimSeat' => ReclaimSeat(rid: rid),
      'skipVote' => SkipVote(rid: rid, accept: f.boolean('accept')),
      'leave' => Leave(rid: rid),
      'ping' => Ping(rid: rid, ts: f.integer('ts')),
      _ => bad('Unknown message type "$t".'),
    };
  }

  static List<String>? _games(Fields f) {
    final v = f.j['games'];
    if (v == null) return null;
    if (v is! List ||
        v.length > 8 ||
        v.any((g) => g is! String || g.length > 16)) {
      bad('Field "games" must be a list of game names.');
    }
    return List.unmodifiable(v.cast<String>());
  }

  static CreateRoom _createRoom(Fields f, String? rid) {
    final gameWire = f.optStr('game', max: 16);
    final GameKind game;
    try {
      game =
          gameWire == null ? GameKind.twentyNine : GameKind.fromWire(gameWire);
    } on FormatException {
      bad('Field "game" must be "29" or "poker".');
    }
    final seats =
        f.optInt('seats', min: PokerConfig.minSeats, max: PokerConfig.maxSeats);
    if (game == GameKind.twentyNine && seats != null && seats != 4) {
      bad('A 29 room has 4 seats.');
    }
    final count = game == GameKind.poker ? seats ?? defaultPokerSeats : 4;
    final seat = f.optSeat('seat',
        max: game == GameKind.poker ? count - 1 : defaultMaxSeat);
    return CreateRoom(
      rid: rid,
      botDifficulty: _difficulty(f, 'botDifficulty'),
      seat: seat,
      game: game,
      seats: seats,
    );
  }

  static PokerMove _pokerMove(Map<String, Object?> j) {
    try {
      final m = PokerMove.fromJson(j);
      if (m.toJson()['amountTo'] case final int a when a < 0 || a > 1 << 40) {
        bad('Field "move" has a bad amount.');
      }
      return m;
    } on ProtocolException {
      rethrow;
    } on Object {
      bad('Field "move" is not a valid poker move.');
    }
  }

  static Move _move(Map<String, Object?> j) {
    try {
      return Move.fromJson(j);
    } on Object {
      // FormatException, TypeError (wrong field types), ArgumentError
      // (unknown enum name): all are a bad request.
      bad('Field "move" is not a valid move.');
    }
  }
}

class Hello extends ClientMsg {
  const Hello({
    super.rid,
    required this.protocol,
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
  final String? roomId;
  final int? lastVersion;

  /// The games this client can play (`"29"`, `"poker"`). Optional; absent
  /// means `["29"]` (clients from before poker). Joining a poker room
  /// needs `"poker"` here (else `upgrade_required`).
  final List<String>? games;

  /// Whether the client declared it can play [g].
  bool supports(GameKind g) =>
      g == GameKind.twentyNine || (games?.contains(g.wire) ?? false);
  @override
  String get t => 'hello';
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

class CreateRoom extends ClientMsg {
  const CreateRoom({
    super.rid,
    required this.botDifficulty,
    this.seat,
    this.game = GameKind.twentyNine,
    this.seats,
  });
  final BotDifficulty botDifficulty;
  final int? seat;

  /// Optional on the wire (`"29"` when absent, so older clients get 29).
  final GameKind game;

  /// Poker only: the number of seats, `PokerConfig.minSeats..maxSeats`
  /// (default [defaultPokerSeats]). A 29 room always has 4.
  final int? seats;

  /// The room's seat count.
  int get seatCount => game == GameKind.poker ? seats ?? defaultPokerSeats : 4;
  @override
  String get t => 'createRoom';
  @override
  Map<String, Object?> body() => {
        'botDifficulty': botDifficulty.name,
        if (seat != null) 'seat': seat,
        if (game != GameKind.twentyNine) 'game': game.wire,
        if (seats != null) 'seats': seats,
      };
}

class JoinRoom extends ClientMsg {
  const JoinRoom({super.rid, required this.code, this.seat});
  final String code;
  final int? seat;
  @override
  String get t => 'joinRoom';
  @override
  Map<String, Object?> body() => {'code': code, if (seat != null) 'seat': seat};
}

class Sit extends ClientMsg {
  const Sit({super.rid, required this.seat});
  final int seat;
  @override
  String get t => 'sit';
  @override
  Map<String, Object?> body() => {'seat': seat};
}

class Swap extends ClientMsg {
  const Swap({super.rid, required this.a, required this.b});
  final int a;
  final int b;
  @override
  String get t => 'swap';
  @override
  Map<String, Object?> body() => {'a': a, 'b': b};
}

class Kick extends ClientMsg {
  const Kick({super.rid, required this.playerId});
  final String playerId;
  @override
  String get t => 'kick';
  @override
  Map<String, Object?> body() => {'playerId': playerId};
}

class SetBots extends ClientMsg {
  const SetBots({super.rid, required this.botDifficulty});
  final BotDifficulty botDifficulty;
  @override
  String get t => 'setBots';
  @override
  Map<String, Object?> body() => {'botDifficulty': botDifficulty.name};
}

/// Poker lobby, host only: change the number of seats
/// (`PokerConfig.minSeats..maxSeats`). See README "setSeats".
class SetSeats extends ClientMsg {
  const SetSeats({super.rid, required this.seats});
  final int seats;
  @override
  String get t => 'setSeats';
  @override
  Map<String, Object?> body() => {'seats': seats};
}

class Ready extends ClientMsg {
  const Ready({super.rid, required this.ready});
  final bool ready;
  @override
  String get t => 'ready';
  @override
  Map<String, Object?> body() => {'ready': ready};
}

class Start extends ClientMsg {
  const Start({super.rid, this.botForAbsent = false});

  /// Start even though some seated humans are offline: a bot plays each
  /// offline seat (it stays theirs; they take it back when they
  /// reconnect). Connected humans must still be ready. Optional on the
  /// wire; older clients never send it.
  final bool botForAbsent;
  @override
  String get t => 'start';
  @override
  Map<String, Object?> body() =>
      botForAbsent ? const {'botForAbsent': true} : const {};
}

/// A game move. There is deliberately no seat field.
class ActionMsg extends ClientMsg {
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
  Map<String, Object?> body() => {
        'actionId': actionId,
        'expectedVersion': expectedVersion,
        'move': move.toJson(),
      };
}

/// A poker move (poker rooms only). Like [ActionMsg], no seat field.
class PokerActionMsg extends ClientMsg {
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
  Map<String, Object?> body() => {
        'actionId': actionId,
        'expectedVersion': expectedVersion,
        'move': move.toJson(),
      };
}

class HandAck extends ClientMsg {
  const HandAck({super.rid, required this.handNumber});
  final int handNumber;
  @override
  String get t => 'handAck';
  @override
  Map<String, Object?> body() => {'handNumber': handNumber};
}

class ReclaimSeat extends ClientMsg {
  const ReclaimSeat({super.rid});
  @override
  String get t => 'reclaimSeat';
  @override
  Map<String, Object?> body() => const {};
}

class SkipVote extends ClientMsg {
  const SkipVote({super.rid, required this.accept});
  final bool accept;
  @override
  String get t => 'skipVote';
  @override
  Map<String, Object?> body() => {'accept': accept};
}

class Leave extends ClientMsg {
  const Leave({super.rid});
  @override
  String get t => 'leave';
  @override
  Map<String, Object?> body() => const {};
}

class Ping extends ClientMsg {
  const Ping({super.rid, required this.ts});
  final int ts;
  @override
  String get t => 'ping';
  @override
  Map<String, Object?> body() => {'ts': ts};
}
