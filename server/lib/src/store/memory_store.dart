import 'dart:convert';

import 'room_store.dart';

/// In-memory [RoomStore] for tests and `STORE=memory`. Snapshots are
/// deep-copied through JSON text, so a room that does not survive
/// serialization fails here exactly like it would in SQLite.
///
/// Test hooks: [failNextCommits] (transient or conflict), [commitCount],
/// [history] (every committed snapshot when [keepHistory]).
class InMemoryRoomStore implements RoomStore {
  InMemoryRoomStore({this.keepHistory = false});

  final bool keepHistory;
  final Map<String, StoredRoom> _rooms = {};
  final Map<String, List<CommittedAction>> _actions = {};

  /// Every successful commit/insert, in order (only when [keepHistory]).
  final List<StoredRoom> history = [];

  int commitCount = 0;
  int insertCount = 0;
  int _failTransient = 0;
  int _failConflict = 0;
  bool closed = false;

  /// The next [n] commits throw [StoreUnavailableException] (or
  /// [StoreConflictException] when [conflict]).
  void failNextCommits(int n, {bool conflict = false}) {
    if (conflict) {
      _failConflict = n;
    } else {
      _failTransient = n;
    }
  }

  StoredRoom _copy(StoredRoom r) => StoredRoom(
        roomId: r.roomId,
        code: r.code,
        status: r.status,
        revision: r.revision,
        memberUids: List.of(r.memberUids),
        snapshot:
            (jsonDecode(jsonEncode(r.snapshot)) as Map).cast<String, Object?>(),
        updatedAtMs: r.updatedAtMs,
        expireAtMs: r.expireAtMs,
      );

  CommittedAction _copyAction(CommittedAction a) => CommittedAction(
        roomId: a.roomId,
        revision: a.revision,
        matchNo: a.matchNo,
        stateVersion: a.stateVersion,
        seat: a.seat,
        actionId: a.actionId,
        source: a.source,
        move: (jsonDecode(jsonEncode(a.move)) as Map).cast<String, Object?>(),
        atMs: a.atMs,
      );

  void _checkOpen() {
    if (closed) throw StateError('Store is closed.');
  }

  bool _codeTaken(String code, String exceptRoomId) => _rooms.values
      .any((r) => r.isOpen && r.code == code && r.roomId != exceptRoomId);

  @override
  Future<void> insertRoom(StoredRoom room) async {
    _checkOpen();
    if (room.revision != 1) {
      throw ArgumentError.value(room.revision, 'revision', 'must be 1');
    }
    if (_rooms.containsKey(room.roomId)) {
      throw StoreConflictException('Room ${room.roomId} exists.');
    }
    if (room.isOpen && _codeTaken(room.code, room.roomId)) {
      throw CodeTakenException(room.code);
    }
    final c = _copy(room);
    _rooms[room.roomId] = c;
    _actions[room.roomId] = [];
    insertCount++;
    if (keepHistory) history.add(_copy(c));
  }

  @override
  Future<StoredRoom?> loadRoom(String roomId) async {
    _checkOpen();
    final r = _rooms[roomId];
    return r == null ? null : _copy(r);
  }

  @override
  Future<String?> findOpenRoomByCode(String code) async {
    _checkOpen();
    for (final r in _rooms.values) {
      if (r.isOpen && r.code == code) return r.roomId;
    }
    return null;
  }

  @override
  Future<String?> findOpenRoomForUid(String uid) async {
    _checkOpen();
    for (final r in _rooms.values) {
      if (r.isOpen && r.memberUids.contains(uid)) return r.roomId;
    }
    return null;
  }

  @override
  Future<void> commit(RoomCommit commit) async {
    _checkOpen();
    if (_failConflict > 0) {
      _failConflict--;
      throw const StoreConflictException('Injected conflict.');
    }
    if (_failTransient > 0) {
      _failTransient--;
      throw const StoreUnavailableException('Injected failure.');
    }
    final next = commit.room;
    final cur = _rooms[next.roomId];
    if (cur == null) {
      throw StoreConflictException('Room ${next.roomId} does not exist.');
    }
    if (cur.revision != commit.expectedRevision) {
      throw StoreConflictException(
          'Revision is ${cur.revision}, expected ${commit.expectedRevision}.');
    }
    if (next.revision != commit.expectedRevision + 1) {
      throw ArgumentError('New revision must be expectedRevision + 1.');
    }
    if (next.isOpen && _codeTaken(next.code, next.roomId)) {
      throw CodeTakenException(next.code);
    }
    final c = _copy(next);
    _rooms[next.roomId] = c;
    if (commit.action != null) {
      _actions[next.roomId]!.add(_copyAction(commit.action!));
    }
    commitCount++;
    if (keepHistory) history.add(_copy(c));
  }

  @override
  Future<List<StoredRoom>> listActiveRooms() async {
    _checkOpen();
    return [
      for (final r in _rooms.values)
        if (r.isOpen) _copy(r)
    ];
  }

  @override
  Future<List<CommittedAction>> loadActions(String roomId) async {
    _checkOpen();
    return [
      for (final a in _actions[roomId] ?? const <CommittedAction>[])
        _copyAction(a)
    ];
  }

  @override
  Future<int> purgeExpired(int nowMs) async {
    _checkOpen();
    final dead = [
      for (final r in _rooms.values)
        if (r.expireAtMs <= nowMs) r.roomId
    ];
    for (final id in dead) {
      _rooms.remove(id);
      _actions.remove(id);
    }
    return dead.length;
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}
