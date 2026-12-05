/// Client → server messages of protocol v1 (server.md §4.2), with strict
/// parsing (§8.3). Unknown fields are ignored; anything malformed throws a
/// [ProtocolException] with [ErrorCode.badRequest].
///
/// Note: no message carries a seat for *who* acts. The acting seat always
/// comes from the authenticated connection (server.md §3.3 step 1).
library;

import 'package:engine_29/engine_29.dart';

import 'errors.dart';
import 'validation.dart';

enum BotDifficulty { easy, hard }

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
  static ClientMsg fromJson(Object? json) {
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
        ),
      'createRoom' => CreateRoom(
          rid: rid,
          botDifficulty: _difficulty(f, 'botDifficulty'),
          seat: f.optSeat('seat'),
        ),
      'joinRoom' => JoinRoom(
          rid: rid,
          code: f.str('code', pattern: roomCodePattern),
          seat: f.optSeat('seat'),
        ),
      'sit' => Sit(rid: rid, seat: f.seat('seat')),
      'swap' => Swap(rid: rid, a: f.seat('a'), b: f.seat('b')),
      'kick' =>
        Kick(rid: rid, playerId: f.str('playerId', pattern: playerIdPattern)),
      'setBots' =>
        SetBots(rid: rid, botDifficulty: _difficulty(f, 'botDifficulty')),
      'ready' => Ready(rid: rid, ready: f.boolean('ready')),
      'start' => Start(
          rid: rid, botForAbsent: f.optBool('botForAbsent') ?? false),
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
  });
  final int protocol;
  final String token;
  final String appVersion;
  final String name;
  final String? roomId;
  final int? lastVersion;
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
      };
}

class CreateRoom extends ClientMsg {
  const CreateRoom({super.rid, required this.botDifficulty, this.seat});
  final BotDifficulty botDifficulty;
  final int? seat;
  @override
  String get t => 'createRoom';
  @override
  Map<String, Object?> body() => {
        'botDifficulty': botDifficulty.name,
        if (seat != null) 'seat': seat,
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
