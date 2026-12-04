/// Persistence boundary for rooms (server.md §3, PLAN-friends §0: one VM,
/// `STORE=memory|sqlite`, no Firestore, no leases).
///
/// The store works on serialized rooms ([StoredRoom.snapshot] is
/// `Room.toJson()`), so implementations need no game knowledge.
///
/// Contract every implementation must satisfy (checked by
/// `test/store/room_store_contract.dart`, which S4 runs against
/// `SqliteRoomStore` too):
/// - [commit] is atomic: the new snapshot, its revision and (if given) the
///   action-log entry are all written, or nothing is.
/// - [commit] is conditional: it succeeds only if the stored revision equals
///   [RoomCommit.expectedRevision]; otherwise [StoreConflictException] and
///   nothing is written. (Single instance, so this only guards bugs and a
///   second process accidentally opening the same file.)
/// - A failure that may succeed on retry throws [StoreUnavailableException];
///   the store must then be unchanged.
/// - Returned objects are independent copies (mutating them never changes
///   the store).
/// - Codes are unique among rooms whose status is not `closed`.
library;

/// One room as persisted.
class StoredRoom {
  const StoredRoom({
    required this.roomId,
    required this.code,
    required this.status,
    required this.revision,
    required this.memberUids,
    required this.snapshot,
    required this.updatedAtMs,
    required this.expireAtMs,
  });

  final String roomId;

  /// 6-digit join code; unique among non-closed rooms.
  final String code;

  /// `lobby` / `playing` / `closed`.
  final String status;

  /// Increases by exactly 1 on every commit (1 on insert).
  final int revision;

  /// Uids of seated humans who may resume this room (for "find my room").
  final List<String> memberUids;

  /// `Room.toJson()`: everything needed to rebuild the room, including the
  /// full `MatchState` (server-only data).
  final Map<String, Object?> snapshot;
  final int updatedAtMs;

  /// After this time the room may be purged ([RoomStore.purgeExpired]).
  final int expireAtMs;

  bool get isOpen => status != 'closed';
}

/// One accepted game action, appended to the room's log in the same atomic
/// commit as the snapshot that contains its result (for disputes/debugging;
/// server-only).
class CommittedAction {
  const CommittedAction({
    required this.roomId,
    required this.revision,
    required this.matchNo,
    required this.stateVersion,
    required this.seat,
    required this.actionId,
    required this.source,
    required this.move,
    required this.atMs,
  });
  final String roomId;

  /// Room revision written by this commit.
  final int revision;
  final int matchNo;

  /// Version *after* the action.
  final int stateVersion;
  final int seat;
  final String actionId;

  /// `human` / `bot` / `timeout`.
  final String source;

  /// `Move.toJson()`.
  final Map<String, Object?> move;
  final int atMs;

  Map<String, Object?> toJson() => {
        'roomId': roomId,
        'revision': revision,
        'matchNo': matchNo,
        'stateVersion': stateVersion,
        'seat': seat,
        'actionId': actionId,
        'source': source,
        'move': move,
        'atMs': atMs,
      };
}

class RoomCommit {
  const RoomCommit({
    required this.room,
    required this.expectedRevision,
    this.action,
  });

  /// The new room row; `room.revision` must be `expectedRevision + 1`.
  final StoredRoom room;
  final int expectedRevision;
  final CommittedAction? action;
}

/// The stored revision is not the expected one; nothing was written.
class StoreConflictException implements Exception {
  const StoreConflictException(this.message);
  final String message;
  @override
  String toString() => 'StoreConflictException: $message';
}

/// Another non-closed room already uses this code; nothing was written.
class CodeTakenException implements Exception {
  const CodeTakenException(this.code);
  final String code;
  @override
  String toString() => 'CodeTakenException';
}

/// Transient failure (e.g. SQLITE_BUSY, disk full); the store is unchanged
/// and the operation may be retried.
class StoreUnavailableException implements Exception {
  const StoreUnavailableException(this.message);
  final String message;
  @override
  String toString() => 'StoreUnavailableException: $message';
}

abstract interface class RoomStore {
  /// Inserts a new room (revision must be 1). Throws [CodeTakenException] if
  /// a non-closed room has the same code, [StoreConflictException] if the
  /// roomId exists.
  Future<void> insertRoom(StoredRoom room);

  /// The room, or null if unknown or purged.
  Future<StoredRoom?> loadRoom(String roomId);

  /// The non-closed room with this code, or null.
  Future<String?> findOpenRoomByCode(String code);

  /// A non-closed room listing [uid] in `memberUids`, or null.
  Future<String?> findOpenRoomForUid(String uid);

  /// Atomic, conditional write of a snapshot plus optional action entry
  /// (see the library doc).
  Future<void> commit(RoomCommit commit);

  /// All non-closed rooms (used at boot to resume rooms, S4).
  Future<List<StoredRoom>> listActiveRooms();

  /// The action log of a room, oldest first.
  Future<List<CommittedAction>> loadActions(String roomId);

  /// Deletes rooms (and their action logs) with `expireAtMs <= nowMs`.
  /// Returns how many rooms were deleted.
  Future<int> purgeExpired(int nowMs);

  Future<void> close();
}
