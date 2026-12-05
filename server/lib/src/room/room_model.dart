/// The persisted room (server.md §3.1). Immutable: the actor builds the next
/// [Room], commits it, and only then swaps it in.
///
/// Connection status is NOT part of the model: it is runtime-only in the
/// actor (every seat starts disconnected after a reload, server.md §3.5).
library;

import 'package:engine_29/engine_29.dart';
import 'package:poker_engine/poker_engine.dart' show PokerState;

import '../protocol/client_messages.dart' show BotDifficulty, GameKind;

enum RoomStatus { lobby, playing, closed }

enum SeatKind { empty, human, bot }

enum SeatControl { human, bot }

class Seat {
  const Seat({
    this.kind = SeatKind.empty,
    this.uid,
    this.name,
    this.playerId,
    this.joinedAtMs,
    this.ready = false,
    this.control = SeatControl.human,
    this.away = false,
    this.leftMatch = false,
    this.timeouts = 0,
    this.pendingReclaim = false,
    this.wins = 0,
  });

  static const Seat empty = Seat();

  /// Poker: matches won in this room by the seat's player (moves with the
  /// seat on sit / swap). Always 0 in 29 rooms (they count team wins).
  final int wins;

  final SeatKind kind;

  /// Humans only. Server-side; never sent to clients.
  final String? uid;
  final String? name;

  /// Room-scoped public id (`p1`, `p2`, …), for humans and bots.
  final String? playerId;
  final int? joinedAtMs;

  /// Lobby flag (also the post-match rematch vote).
  final bool ready;

  /// Who plays this seat now. Bots are always [SeatControl.bot]; a human
  /// seat is bot-controlled after leaving the match (S1), or after a
  /// disconnect grace / repeated timeouts (S3).
  final SeatControl control;

  /// Marked after repeated turn timeouts (S3).
  final bool away;

  /// The human left during play: bot plays the seat for the rest of the
  /// match and the uid cannot reclaim it.
  final bool leftMatch;

  /// Consecutive turn timeouts (S3 uses it for `away`).
  final int timeouts;

  /// `reclaimSeat` received: control returns at the next trick boundary.
  final bool pendingReclaim;

  bool get isEmpty => kind == SeatKind.empty;
  bool get isHuman => kind == SeatKind.human;
  bool get isBot => kind == SeatKind.bot;

  /// A human who still belongs to the room (may resume/reconnect).
  bool get isMember => isHuman && !leftMatch;

  Seat copyWith({
    bool? ready,
    SeatControl? control,
    bool? away,
    bool? leftMatch,
    int? timeouts,
    bool? pendingReclaim,
    String? name,
    int? wins,
  }) =>
      Seat(
        wins: wins ?? this.wins,
        kind: kind,
        uid: uid,
        name: name ?? this.name,
        playerId: playerId,
        joinedAtMs: joinedAtMs,
        ready: ready ?? this.ready,
        control: control ?? this.control,
        away: away ?? this.away,
        leftMatch: leftMatch ?? this.leftMatch,
        timeouts: timeouts ?? this.timeouts,
        pendingReclaim: pendingReclaim ?? this.pendingReclaim,
      );

  Map<String, Object?> toJson() => {
        'kind': kind.name,
        'uid': uid,
        'name': name,
        'playerId': playerId,
        'joinedAtMs': joinedAtMs,
        'ready': ready,
        'control': control.name,
        'away': away,
        'leftMatch': leftMatch,
        'timeouts': timeouts,
        'pendingReclaim': pendingReclaim,
        if (wins != 0) 'wins': wins,
      };

  factory Seat.fromJson(Map<String, Object?> j) => Seat(
        kind: SeatKind.values.byName(j['kind'] as String),
        uid: j['uid'] as String?,
        name: j['name'] as String?,
        playerId: j['playerId'] as String?,
        joinedAtMs: j['joinedAtMs'] as int?,
        ready: j['ready'] as bool? ?? false,
        control: SeatControl.values.byName(j['control'] as String? ?? 'human'),
        away: j['away'] as bool? ?? false,
        leftMatch: j['leftMatch'] as bool? ?? false,
        timeouts: j['timeouts'] as int? ?? 0,
        pendingReclaim: j['pendingReclaim'] as bool? ?? false,
        wins: j['wins'] as int? ?? 0,
      );
}

/// An accepted action id remembered for idempotent retries.
class DedupeEntry {
  const DedupeEntry(this.actionId, this.version);
  final String actionId;

  /// Version after the action.
  final int version;
  Map<String, Object?> toJson() => {'a': actionId, 'v': version};
  factory DedupeEntry.fromJson(Map<String, Object?> j) =>
      DedupeEntry(j['a'] as String, j['v'] as int);
}

class ActiveMatch {
  const ActiveMatch({
    required this.state,
    required this.matchNo,
    required this.startedAtMs,
    required this.firstDealer,
  });

  /// Full authoritative state — server-only, never serialized to a client.
  final MatchState state;
  final int matchNo;
  final int startedAtMs;
  final int firstDealer;

  ActiveMatch withState(MatchState s) => ActiveMatch(
      state: s,
      matchNo: matchNo,
      startedAtMs: startedAtMs,
      firstDealer: firstDealer);

  Map<String, Object?> toJson() => {
        'state': state.toJson(),
        'matchNo': matchNo,
        'startedAtMs': startedAtMs,
        'firstDealer': firstDealer,
      };

  factory ActiveMatch.fromJson(Map<String, Object?> j) => ActiveMatch(
        state: MatchState.fromJson((j['state'] as Map).cast<String, Object?>()),
        matchNo: j['matchNo'] as int,
        startedAtMs: j['startedAtMs'] as int,
        firstDealer: j['firstDealer'] as int,
      );
}

/// A poker room's current match, or its finished one while in the
/// post-match lobby.
class PokerMatch {
  const PokerMatch({
    required this.state,
    required this.matchNo,
    required this.startedAtMs,
  });

  /// Full authoritative state (deck, every hole card, the seed) —
  /// server-only, never serialized to a client.
  final PokerState state;
  final int matchNo;
  final int startedAtMs;

  PokerMatch withState(PokerState s) =>
      PokerMatch(state: s, matchNo: matchNo, startedAtMs: startedAtMs);

  Map<String, Object?> toJson() => {
        'state': state.toJson(),
        'matchNo': matchNo,
        'startedAtMs': startedAtMs,
      };

  factory PokerMatch.fromJson(Map<String, Object?> j) => PokerMatch(
        state: PokerState.fromJson((j['state'] as Map).cast<String, Object?>()),
        matchNo: j['matchNo'] as int,
        startedAtMs: j['startedAtMs'] as int,
      );
}

class Room {
  const Room({
    required this.roomId,
    required this.code,
    required this.status,
    required this.hostUid,
    required this.seats,
    required this.botDifficulty,
    this.match,
    this.matchNo = 0,
    this.dedupe = const [[], [], [], []],
    this.teamWins = const [0, 0],
    this.bannedUids = const [],
    this.nextPlayerNo = 1,
    required this.createdAtMs,
    required this.updatedAtMs,
    this.closeReason,
    this.game = GameKind.twentyNine,
    this.poker,
  });

  static const int format = 1;

  /// The game this room plays (fixed at creation).
  final GameKind game;

  /// Poker rooms: the current match, or the finished one in the post-match
  /// lobby; null before the first start (and always null for 29).
  final PokerMatch? poker;

  bool get isPoker => game == GameKind.poker;

  /// Number of seats ([seats] has this many entries): 4 for 29.
  int get seatCount => seats.length;

  final String roomId;
  final String code;
  final RoomStatus status;
  final String hostUid;
  final List<Seat> seats;
  final BotDifficulty botDifficulty;

  /// The current match, or the finished one while in the post-match lobby;
  /// null before the first start.
  final ActiveMatch? match;

  /// Matches started in this room.
  final int matchNo;

  /// Per seat, the last accepted human action ids (oldest first). Cleared
  /// when a match starts.
  final List<List<DedupeEntry>> dedupe;
  final List<int> teamWins;
  final List<String> bannedUids;
  final int nextPlayerNo;
  final int createdAtMs;
  final int updatedAtMs;
  final String? closeReason;

  /// Seat of a member [uid] (not counting seats it left), or null.
  int? seatOf(String uid) {
    for (var i = 0; i < seats.length; i++) {
      if (seats[i].isMember && seats[i].uid == uid) return i;
    }
    return null;
  }

  int? seatOfPlayer(String playerId) {
    for (var i = 0; i < seats.length; i++) {
      if (seats[i].playerId == playerId) return i;
    }
    return null;
  }

  int? get hostSeat => seatOf(hostUid);

  Set<String> get memberUids => {
        for (final s in seats)
          if (s.isMember) s.uid!
      };

  bool get isOpen => status != RoomStatus.closed;

  Room copyWith({
    RoomStatus? status,
    String? hostUid,
    List<Seat>? seats,
    BotDifficulty? botDifficulty,
    ActiveMatch? match,
    int? matchNo,
    List<List<DedupeEntry>>? dedupe,
    List<int>? teamWins,
    List<String>? bannedUids,
    int? nextPlayerNo,
    int? updatedAtMs,
    String? closeReason,
    PokerMatch? poker,
    bool clearPoker = false,
  }) =>
      Room(
        game: game,
        poker: clearPoker ? null : poker ?? this.poker,
        roomId: roomId,
        code: code,
        status: status ?? this.status,
        hostUid: hostUid ?? this.hostUid,
        seats: List.unmodifiable(seats ?? this.seats),
        botDifficulty: botDifficulty ?? this.botDifficulty,
        match: match ?? this.match,
        matchNo: matchNo ?? this.matchNo,
        dedupe: dedupe ?? this.dedupe,
        teamWins: List.unmodifiable(teamWins ?? this.teamWins),
        bannedUids: List.unmodifiable(bannedUids ?? this.bannedUids),
        nextPlayerNo: nextPlayerNo ?? this.nextPlayerNo,
        createdAtMs: createdAtMs,
        updatedAtMs: updatedAtMs ?? this.updatedAtMs,
        closeReason: closeReason ?? this.closeReason,
      );

  Room withSeat(int i, Seat s) => copyWith(
      seats: [for (var k = 0; k < seats.length; k++) k == i ? s : seats[k]]);

  Map<String, Object?> toJson() => {
        'format': format,
        'roomId': roomId,
        'code': code,
        'status': status.name,
        'hostUid': hostUid,
        'seats': [for (final s in seats) s.toJson()],
        'botDifficulty': botDifficulty.name,
        'match': match?.toJson(),
        'matchNo': matchNo,
        'dedupe': [
          for (final d in dedupe) [for (final e in d) e.toJson()]
        ],
        'teamWins': teamWins,
        'bannedUids': bannedUids,
        'nextPlayerNo': nextPlayerNo,
        'createdAtMs': createdAtMs,
        'updatedAtMs': updatedAtMs,
        'closeReason': closeReason,
        if (game != GameKind.twentyNine) 'game': game.wire,
        if (poker != null) 'poker': poker!.toJson(),
      };

  factory Room.fromJson(Map<String, Object?> j) {
    if (j['format'] != format) {
      throw FormatException('Unsupported room format: ${j['format']}');
    }
    Map<String, Object?> obj(Object? v) => (v as Map).cast<String, Object?>();
    return Room(
      roomId: j['roomId'] as String,
      code: j['code'] as String,
      status: RoomStatus.values.byName(j['status'] as String),
      hostUid: j['hostUid'] as String,
      seats: List.unmodifiable(
          [for (final s in j['seats'] as List) Seat.fromJson(obj(s))]),
      botDifficulty: BotDifficulty.values.byName(j['botDifficulty'] as String),
      match: j['match'] == null ? null : ActiveMatch.fromJson(obj(j['match'])),
      matchNo: j['matchNo'] as int,
      dedupe: [
        for (final d in j['dedupe'] as List)
          [for (final e in d as List) DedupeEntry.fromJson(obj(e))]
      ],
      teamWins: List.unmodifiable((j['teamWins'] as List).cast<int>()),
      bannedUids: List.unmodifiable((j['bannedUids'] as List).cast<String>()),
      nextPlayerNo: j['nextPlayerNo'] as int,
      createdAtMs: j['createdAtMs'] as int,
      updatedAtMs: j['updatedAtMs'] as int,
      closeReason: j['closeReason'] as String?,
      game: GameKind.fromWire(j['game'] as String? ?? '29'),
      poker: j['poker'] == null ? null : PokerMatch.fromJson(obj(j['poker'])),
    );
  }
}
