/// Finds and creates rooms: code → roomId, roomId → [RoomActor],
/// uid → roomId (server.md §2 `registry.dart`). Loads rooms from the store
/// on demand (after a restart, S4).
library;

import 'dart:async';

import '../bots/bot_runner.dart';
import '../clock/clock.dart';
import '../config.dart';
import '../net/outbox.dart';
import '../protocol/client_messages.dart';
import '../protocol/errors.dart';
import '../store/room_store.dart';
import 'codes.dart';
import 'room_actor.dart';
import 'room_model.dart';
import 'room_policy.dart';

class RoomRegistry implements RoomListener {
  RoomRegistry({
    required this.store,
    required this.bots,
    required this.clock,
    required this.config,
    required this.ids,
    RoomPolicy Function()? policyFactory,
    LogFn? log,
  })  : policyFactory = policyFactory ?? RoomPolicy.new,
        _log = log ?? _noLog;

  static void _noLog(String _) {}

  final RoomStore store;
  final BotRunner bots;
  final Clock clock;
  final ServerConfig config;
  final IdGenerator ids;

  /// Builds the timer/takeover policy for each room (S3 passes its own).
  final RoomPolicy Function() policyFactory;
  final LogFn _log;

  final Map<String, RoomActor> _byId = {};
  final Map<String, String> _codes = {};
  final Map<String, String> _members = {};
  final Map<String, Future<RoomActor?>> _loading = {};
  Future<void> _tail = Future<void>.value();
  bool _stopped = false;

  /// True after [stopAll] (server shutdown).
  bool get isStopped => _stopped;

  /// Rooms currently in memory.
  Iterable<RoomActor> get actors => _byId.values;
  int get openRoomCount => _byId.length;

  /// Serializes create/join so membership checks cannot race.
  Future<T> _serial<T>(Future<T> Function() work) {
    final c = Completer<T>();
    _tail = _tail.then((_) async {
      try {
        c.complete(await work());
      } catch (e, st) {
        c.completeError(e, st);
      }
    });
    return c.future;
  }

  RoomActor _newActor(Room room, int revision) {
    final a = room.isPoker
        ? PokerRoomActor(
            room: room,
            revision: revision,
            store: store,
            bots: bots,
            clock: clock,
            config: config,
            ids: ids,
            policy: policyFactory(),
            listener: this,
            log: _log,
          )
        : RoomActor(
            room: room,
            revision: revision,
            store: store,
            bots: bots,
            clock: clock,
            config: config,
            ids: ids,
            policy: policyFactory(),
            listener: this,
            log: _log,
          );
    _byId[room.roomId] = a;
    _codes[room.code] = room.roomId;
    for (final uid in room.memberUids) {
      _members[uid] = room.roomId;
    }
    return a;
  }

  /// The in-memory actor, or the room loaded from the store; null if it is
  /// unknown or closed.
  Future<RoomActor?> actorFor(String roomId) {
    if (_stopped) return Future.value(null);
    final a = _byId[roomId];
    if (a != null) return Future.value(a);
    return _loading[roomId] ??= () async {
      try {
        final row = await store.loadRoom(roomId);
        if (row == null || !row.isOpen || _stopped) return null;
        if (_byId[roomId] != null) return _byId[roomId];
        return _newActor(Room.fromJson(row.snapshot), row.revision);
      } finally {
        _loading.remove(roomId);
      }
    }();
  }

  /// The open room [uid] is seated in, if any.
  Future<String?> roomIdForUid(String uid) async {
    final id = _members[uid];
    if (id != null) return id;
    return store.findOpenRoomForUid(uid);
  }

  /// `createRoom`: the host sits at `msg.seat` (default 0). Replies `room`.
  /// `msg.game` picks 29 (4 seats) or poker (`msg.seatCount` seats).
  Future<RoomActor> createRoom(
          String uid, String name, CreateRoom msg, Outbox out) =>
      _serial(() async {
        if (_stopped) {
          throw const ProtocolException(
              ErrorCode.serverFull, 'Server is restarting; try again.');
        }
        final existing = await roomIdForUid(uid);
        if (existing != null && await actorFor(existing) != null) {
          throw ProtocolException(
              ErrorCode.alreadyInRoom, 'You are already in a room.',
              roomId: existing);
        }
        if (_byId.length >= config.maxOpenRooms) {
          throw const ProtocolException(
              ErrorCode.serverFull, 'Too many rooms open; try later.');
        }
        final now = clock.nowMs();
        for (var attempt = 0; attempt < 5; attempt++) {
          final code = await pickFreeCode(
            ids,
            (c) async =>
                _codes.containsKey(c) ||
                await store.findOpenRoomByCode(c) != null,
            attempts: config.codeAttempts,
          );
          if (code == null) {
            throw const ProtocolException(
                ErrorCode.serverFull, 'No free room code.');
          }
          final seat = msg.seat ?? 0;
          final count = msg.seatCount;
          final room = Room(
            roomId: ids.roomId(),
            code: code,
            status: RoomStatus.lobby,
            hostUid: uid,
            botDifficulty: msg.botDifficulty,
            game: msg.game,
            dedupe: [for (var i = 0; i < count; i++) const <DedupeEntry>[]],
            seats: List.unmodifiable([
              for (var i = 0; i < count; i++)
                i == seat
                    ? Seat(
                        kind: SeatKind.human,
                        uid: uid,
                        name: name,
                        playerId: 'p1',
                        joinedAtMs: now,
                        ready: true)
                    : Seat.empty
            ]),
            nextPlayerNo: 2,
            createdAtMs: now,
            updatedAtMs: now,
          );
          try {
            await store.insertRoom(StoredRoom(
              roomId: room.roomId,
              code: room.code,
              status: room.status.name,
              revision: 1,
              memberUids: [uid],
              snapshot: room.toJson(),
              updatedAtMs: now,
              expireAtMs: now + config.closedRetention.inMilliseconds,
            ));
          } on CodeTakenException {
            continue;
          } on StoreConflictException {
            continue; // roomId collision (practically impossible): retry
          } on StoreUnavailableException {
            throw const ProtocolException(
                ErrorCode.storageUnavailable, 'Could not save; try again.');
          }
          final actor = _newActor(room, 1);
          await actor.attach(uid, out, re: msg.rid);
          return actor;
        }
        throw const ProtocolException(
            ErrorCode.serverFull, 'No free room code.');
      });

  /// `joinRoom` by code (also a resume if the uid is already seated there).
  /// [canPlay] says which games the client declared in `hello.games`; a
  /// room of another game answers `upgrade_required`.
  Future<void> joinRoom(String uid, String name, JoinRoom msg, Outbox out,
          {bool Function(GameKind)? canPlay}) =>
      _serial(() async {
        final roomId =
            _codes[msg.code] ?? await store.findOpenRoomByCode(msg.code);
        final actor = roomId == null ? null : await actorFor(roomId);
        if (actor == null || actor.isGone) {
          throw const ProtocolException(
              ErrorCode.roomNotFound, 'Room not found.');
        }
        final existing = await roomIdForUid(uid);
        if (existing != null &&
            existing != actor.roomId &&
            await actorFor(existing) != null) {
          throw ProtocolException(
              ErrorCode.alreadyInRoom, 'You are already in a room.',
              roomId: existing);
        }
        if (canPlay != null &&
            !canPlay(actor.room.game) &&
            actor.room.seatOf(uid) == null) {
          throw const ProtocolException(ErrorCode.upgradeRequired,
              'Update the app to play in this room.');
        }
        await actor.join(uid, name, msg, out);
      });

  /// Loads every open room from the store (boot after a restart, S4).
  Future<int> loadActiveRooms() async {
    var n = 0;
    for (final row in await store.listActiveRooms()) {
      if (_stopped) break;
      if (_byId.containsKey(row.roomId)) continue;
      _newActor(Room.fromJson(row.snapshot), row.revision);
      n++;
    }
    return n;
  }

  Future<int> purgeExpired() => store.purgeExpired(clock.nowMs());

  /// Server shutdown: stops every actor (timers cancelled, no further
  /// commits; the stored rooms stay open for the next server) and refuses
  /// to load rooms afterwards.
  void stopAll() {
    _stopped = true;
    for (final a in _byId.values.toList()) {
      a.stop();
    }
    _byId.clear();
    _codes.clear();
    _members.clear();
  }

  // ------------------------------------------------------------ listener

  @override
  void onRoomChanged(RoomActor actor) {
    final id = actor.roomId;
    final members = actor.room.memberUids;
    _members.removeWhere((uid, rid) => rid == id && !members.contains(uid));
    for (final uid in members) {
      _members[uid] = id;
    }
  }

  @override
  void onRoomGone(RoomActor actor) {
    final id = actor.roomId;
    if (identical(_byId[id], actor)) _byId.remove(id);
    _codes.removeWhere((_, rid) => rid == id);
    _members.removeWhere((_, rid) => rid == id);
  }
}
