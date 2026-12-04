/// SQLite-backed [RoomStore] for `STORE=sqlite` (PLAN-friends §0: one VM,
/// one server process, the database file on the VM disk).
///
/// - WAL journal, `synchronous=FULL` (a commit acknowledged to a player is on
///   disk even after power loss), `busy_timeout`, `foreign_keys=ON`.
/// - Schema versions live in `schema_migrations`; [_migrations] are applied
///   in order, each in its own transaction, at open.
/// - Every write is one `BEGIN IMMEDIATE` transaction. Any failure rolls it
///   back, so nothing is half-written:
///   - revision mismatch → [StoreConflictException];
///   - another open room has the code → [CodeTakenException];
///   - `SQLITE_BUSY`/`LOCKED`/`IOERR`/`FULL`/... → [StoreUnavailableException].
/// - All statements on the hot path are prepared once and reused.
///
/// `package:sqlite3` is synchronous; the `Future` API is kept for the
/// [RoomStore] interface. A store must be used from one isolate.
library;

import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'room_store.dart';

/// Opens (creating if needed) the SQLite store at [path]; for `bin/`.
Future<RoomStore> openSqliteStore(String path) async =>
    SqliteRoomStore.open(path);

/// A schema step. Append new ones; never edit a released one.
typedef _Migration = ({int version, List<String> sql});

const List<_Migration> _migrations = [
  (
    version: 1,
    sql: [
      '''
      CREATE TABLE rooms (
        room_id       TEXT    PRIMARY KEY NOT NULL,
        code          TEXT    NOT NULL,
        status        TEXT    NOT NULL,
        revision      INTEGER NOT NULL,
        member_uids   TEXT    NOT NULL,
        snapshot      TEXT    NOT NULL,
        updated_at_ms INTEGER NOT NULL,
        expire_at_ms  INTEGER NOT NULL
      )''',
      // Codes are unique among rooms that are not closed.
      "CREATE UNIQUE INDEX rooms_open_code ON rooms (code) "
          "WHERE status != 'closed'",
      'CREATE INDEX rooms_expire ON rooms (expire_at_ms)',
      'CREATE INDEX rooms_status ON rooms (status)',
      '''
      CREATE TABLE room_members (
        room_id TEXT NOT NULL REFERENCES rooms (room_id) ON DELETE CASCADE,
        uid     TEXT NOT NULL,
        PRIMARY KEY (room_id, uid)
      ) WITHOUT ROWID''',
      'CREATE INDEX room_members_uid ON room_members (uid)',
      '''
      CREATE TABLE room_actions (
        room_id       TEXT    NOT NULL
                      REFERENCES rooms (room_id) ON DELETE CASCADE,
        revision      INTEGER NOT NULL,
        match_no      INTEGER NOT NULL,
        state_version INTEGER NOT NULL,
        seat          INTEGER NOT NULL,
        action_id     TEXT    NOT NULL,
        source        TEXT    NOT NULL,
        move          TEXT    NOT NULL,
        at_ms         INTEGER NOT NULL,
        PRIMARY KEY (room_id, revision)
      ) WITHOUT ROWID''',
    ],
  ),
];

/// Latest schema version this code knows.
int get sqliteSchemaVersion => _migrations.last.version;

/// Points inside a write transaction where tests can inject a failure.
enum SqliteFaultPoint { afterRoomWrite, afterMembers, beforeCommit }

class SqliteRoomStore implements RoomStore {
  SqliteRoomStore._(this.path, this._db) {
    _prepare();
  }

  /// Opens [path] (`:memory:` for a private in-memory database), applies
  /// pragmas and migrations. [busyTimeout] is how long a write waits for
  /// another connection's lock before [StoreUnavailableException].
  factory SqliteRoomStore.open(String path,
      {Duration busyTimeout = const Duration(seconds: 5)}) {
    if (path != ':memory:') {
      final dir = File(path).parent;
      if (!dir.existsSync()) dir.createSync(recursive: true);
    }
    final Database db;
    try {
      db = sqlite3.open(path);
    } on SqliteException catch (e) {
      throw StoreUnavailableException('Cannot open $path: ${e.message}');
    }
    try {
      db.execute('PRAGMA busy_timeout = ${busyTimeout.inMilliseconds}');
      final mode =
          db.select('PRAGMA journal_mode = WAL').first.values.first as String;
      if (path != ':memory:' && mode.toLowerCase() != 'wal') {
        throw StateError('Could not enable WAL (journal_mode=$mode).');
      }
      db.execute('PRAGMA synchronous = FULL');
      db.execute('PRAGMA foreign_keys = ON');
      _migrate(db);
      return SqliteRoomStore._(path, db);
    } catch (e) {
      db.close();
      if (e is SqliteException) {
        throw StoreUnavailableException('Cannot open $path: ${e.message}');
      }
      rethrow;
    }
  }

  final String path;
  final Database _db;
  bool _closed = false;

  /// Test hook: called at each [SqliteFaultPoint] inside write transactions.
  /// Throwing from it simulates a crash/IO error at that point.
  void Function(SqliteFaultPoint point)? faultHook;

  int commitCount = 0;
  int insertCount = 0;
  int _failTransient = 0;
  int _failConflict = 0;

  /// The next [n] commits throw [StoreUnavailableException] (or
  /// [StoreConflictException] when [conflict]) before touching the
  /// database, like [InMemoryRoomStore.failNextCommits].
  void failNextCommits(int n, {bool conflict = false}) {
    if (conflict) {
      _failConflict = n;
    } else {
      _failTransient = n;
    }
  }

  late final PreparedStatement _selRoom;
  late final PreparedStatement _selRevision;
  late final PreparedStatement _selOpenByCode;
  late final PreparedStatement _selOpenForUid;
  late final PreparedStatement _selActive;
  late final PreparedStatement _selActions;
  late final PreparedStatement _insRoom;
  late final PreparedStatement _updRoom;
  late final PreparedStatement _delMembers;
  late final PreparedStatement _insMember;
  late final PreparedStatement _insAction;
  late final PreparedStatement _selExpired;
  late final PreparedStatement _delRoomActions;
  late final PreparedStatement _delRoom;
  late final List<PreparedStatement> _all;

  static const _cols = 'room_id, code, status, revision, member_uids, '
      'snapshot, updated_at_ms, expire_at_ms';

  void _prepare() {
    PreparedStatement p(String sql) => _db.prepare(sql, persistent: true);
    _all = [
      _selRoom = p('SELECT $_cols FROM rooms WHERE room_id = ?'),
      _selRevision = p('SELECT revision FROM rooms WHERE room_id = ?'),
      _selOpenByCode = p("SELECT room_id FROM rooms "
          "WHERE code = ? AND status != 'closed' LIMIT 1"),
      _selOpenForUid = p("SELECT r.room_id FROM room_members m "
          "JOIN rooms r ON r.room_id = m.room_id "
          "WHERE m.uid = ? AND r.status != 'closed' "
          "ORDER BY r.updated_at_ms DESC LIMIT 1"),
      _selActive = p("SELECT $_cols FROM rooms WHERE status != 'closed' "
          "ORDER BY rowid"),
      _selActions = p('SELECT room_id, revision, match_no, state_version, '
          'seat, action_id, source, move, at_ms FROM room_actions '
          'WHERE room_id = ? ORDER BY revision'),
      _insRoom =
          p('INSERT INTO rooms ($_cols) VALUES (?, ?, ?, ?, ?, ?, ?, ?)'),
      _updRoom = p('UPDATE rooms SET code = ?, status = ?, revision = ?, '
          'member_uids = ?, snapshot = ?, updated_at_ms = ?, '
          'expire_at_ms = ? WHERE room_id = ? AND revision = ?'),
      _delMembers = p('DELETE FROM room_members WHERE room_id = ?'),
      _insMember =
          p('INSERT OR IGNORE INTO room_members (room_id, uid) VALUES (?, ?)'),
      _insAction = p('INSERT INTO room_actions (room_id, revision, match_no, '
          'state_version, seat, action_id, source, move, at_ms) '
          'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)'),
      _selExpired = p('SELECT room_id FROM rooms WHERE expire_at_ms <= ?'),
      _delRoomActions = p('DELETE FROM room_actions WHERE room_id = ?'),
      _delRoom = p('DELETE FROM rooms WHERE room_id = ?'),
    ];
  }

  // ------------------------------------------------------------ schema

  static void _migrate(Database db) {
    db.execute('CREATE TABLE IF NOT EXISTS schema_migrations ('
        'version INTEGER PRIMARY KEY NOT NULL, '
        'applied_at_ms INTEGER NOT NULL)');
    final current = db
            .select('SELECT MAX(version) AS v FROM schema_migrations')
            .first['v'] as int? ??
        0;
    if (current > sqliteSchemaVersion) {
      throw StateError('Database schema v$current is newer than this server '
          '(v$sqliteSchemaVersion). Refusing to open.');
    }
    for (final m in _migrations) {
      if (m.version <= current) continue;
      db.execute('BEGIN IMMEDIATE');
      try {
        for (final s in m.sql) {
          db.execute(s);
        }
        db.execute(
            'INSERT INTO schema_migrations (version, applied_at_ms) '
            'VALUES (?, ?)',
            [m.version, DateTime.now().millisecondsSinceEpoch]);
        db.execute('COMMIT');
      } catch (_) {
        if (!db.autocommit) db.execute('ROLLBACK');
        rethrow;
      }
    }
  }

  /// Applied schema versions, oldest first (for tests and ops).
  List<int> get appliedMigrations => [
        for (final r
            in _db.select('SELECT version FROM schema_migrations ORDER BY 1'))
          r['version'] as int
      ];

  // ------------------------------------------------------------ helpers

  void _checkOpen() {
    if (_closed) throw StateError('Store is closed.');
  }

  static const _transient = {
    SqlError.SQLITE_BUSY,
    SqlError.SQLITE_LOCKED,
    SqlError.SQLITE_IOERR,
    SqlError.SQLITE_FULL,
    SqlError.SQLITE_NOMEM,
    SqlError.SQLITE_CANTOPEN,
    SqlError.SQLITE_PROTOCOL,
    SqlError.SQLITE_READONLY,
  };

  static bool _isTransient(SqliteException e) =>
      _transient.contains(e.resultCode);

  static bool _isUnique(SqliteException e) =>
      e.resultCode == SqlError.SQLITE_CONSTRAINT;

  /// Runs [work] in one `BEGIN IMMEDIATE` transaction. On any error the
  /// transaction is rolled back and transient SQLite errors become
  /// [StoreUnavailableException].
  T _write<T>(T Function() work) {
    try {
      _db.execute('BEGIN IMMEDIATE');
    } on SqliteException catch (e) {
      if (_isTransient(e)) {
        throw StoreUnavailableException('begin: ${e.message}');
      }
      rethrow;
    }
    try {
      final r = work();
      _fault(SqliteFaultPoint.beforeCommit);
      _db.execute('COMMIT');
      return r;
    } catch (e) {
      _rollback();
      if (e is SqliteException && _isTransient(e)) {
        throw StoreUnavailableException(e.message);
      }
      rethrow;
    }
  }

  void _rollback() {
    // Some errors (IOERR, FULL, BUSY on COMMIT) already ended the
    // transaction; ROLLBACK is only valid while one is open.
    if (_db.autocommit) return;
    try {
      _db.execute('ROLLBACK');
    } on SqliteException {
      // The connection rolls back on close at the latest.
    }
  }

  T _read<T>(T Function() work) {
    _checkOpen();
    try {
      return work();
    } on SqliteException catch (e) {
      if (_isTransient(e)) throw StoreUnavailableException(e.message);
      rethrow;
    }
  }

  void _fault(SqliteFaultPoint p) => faultHook?.call(p);

  void _writeMembers(StoredRoom room) {
    _delMembers.execute([room.roomId]);
    for (final uid in room.memberUids) {
      _insMember.execute([room.roomId, uid]);
    }
  }

  static StoredRoom _rowToRoom(Row r) => StoredRoom(
        roomId: r['room_id'] as String,
        code: r['code'] as String,
        status: r['status'] as String,
        revision: r['revision'] as int,
        memberUids: (jsonDecode(r['member_uids'] as String) as List)
            .cast<String>()
            .toList(),
        snapshot: (jsonDecode(r['snapshot'] as String) as Map)
            .cast<String, Object?>(),
        updatedAtMs: r['updated_at_ms'] as int,
        expireAtMs: r['expire_at_ms'] as int,
      );

  static CommittedAction _rowToAction(Row r) => CommittedAction(
        roomId: r['room_id'] as String,
        revision: r['revision'] as int,
        matchNo: r['match_no'] as int,
        stateVersion: r['state_version'] as int,
        seat: r['seat'] as int,
        actionId: r['action_id'] as String,
        source: r['source'] as String,
        move: (jsonDecode(r['move'] as String) as Map).cast<String, Object?>(),
        atMs: r['at_ms'] as int,
      );

  // ------------------------------------------------------------ RoomStore

  @override
  Future<void> insertRoom(StoredRoom room) async {
    _checkOpen();
    if (room.revision != 1) {
      throw ArgumentError.value(room.revision, 'revision', 'must be 1');
    }
    final members = jsonEncode(room.memberUids);
    final snapshot = jsonEncode(room.snapshot);
    _write(() {
      if (_selRevision.select([room.roomId]).isNotEmpty) {
        throw StoreConflictException('Room ${room.roomId} exists.');
      }
      try {
        _insRoom.execute([
          room.roomId,
          room.code,
          room.status,
          room.revision,
          members,
          snapshot,
          room.updatedAtMs,
          room.expireAtMs,
        ]);
      } on SqliteException catch (e) {
        if (_isUnique(e)) throw CodeTakenException(room.code);
        rethrow;
      }
      _fault(SqliteFaultPoint.afterRoomWrite);
      _writeMembers(room);
      _fault(SqliteFaultPoint.afterMembers);
    });
    insertCount++;
  }

  @override
  Future<StoredRoom?> loadRoom(String roomId) async => _read(() {
        final rs = _selRoom.select([roomId]);
        return rs.isEmpty ? null : _rowToRoom(rs.first);
      });

  @override
  Future<String?> findOpenRoomByCode(String code) async => _read(() {
        final rs = _selOpenByCode.select([code]);
        return rs.isEmpty ? null : rs.first['room_id'] as String;
      });

  @override
  Future<String?> findOpenRoomForUid(String uid) async => _read(() {
        final rs = _selOpenForUid.select([uid]);
        return rs.isEmpty ? null : rs.first['room_id'] as String;
      });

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
    if (next.revision != commit.expectedRevision + 1) {
      throw ArgumentError('New revision must be expectedRevision + 1.');
    }
    final members = jsonEncode(next.memberUids);
    final snapshot = jsonEncode(next.snapshot);
    final action = commit.action;
    final move = action == null ? null : jsonEncode(action.move);
    _write(() {
      try {
        _updRoom.execute([
          next.code,
          next.status,
          next.revision,
          members,
          snapshot,
          next.updatedAtMs,
          next.expireAtMs,
          next.roomId,
          commit.expectedRevision,
        ]);
      } on SqliteException catch (e) {
        if (_isUnique(e)) throw CodeTakenException(next.code);
        rethrow;
      }
      if (_db.updatedRows == 0) {
        final cur = _selRevision.select([next.roomId]);
        throw StoreConflictException(cur.isEmpty
            ? 'Room ${next.roomId} does not exist.'
            : 'Revision is ${cur.first['revision']}, '
                'expected ${commit.expectedRevision}.');
      }
      _fault(SqliteFaultPoint.afterRoomWrite);
      _writeMembers(next);
      _fault(SqliteFaultPoint.afterMembers);
      if (action != null) {
        _insAction.execute([
          action.roomId,
          action.revision,
          action.matchNo,
          action.stateVersion,
          action.seat,
          action.actionId,
          action.source,
          move,
          action.atMs,
        ]);
      }
    });
    commitCount++;
  }

  @override
  Future<List<StoredRoom>> listActiveRooms() async =>
      _read(() => [for (final r in _selActive.select()) _rowToRoom(r)]);

  @override
  Future<List<CommittedAction>> loadActions(String roomId) async =>
      _read(() => [
            for (final r in _selActions.select([roomId])) _rowToAction(r)
          ]);

  @override
  Future<int> purgeExpired(int nowMs) async {
    _checkOpen();
    return _write(() {
      final ids = [
        for (final r in _selExpired.select([nowMs])) r['room_id'] as String
      ];
      for (final id in ids) {
        _delRoomActions.execute([id]);
        _delMembers.execute([id]);
        _delRoom.execute([id]);
      }
      return ids.length;
    });
  }

  /// Copies the whole database to [destPath] (online, consistent), e.g. for
  /// a backup from inside the process. Ops normally use `tool/backup.sh`.
  void backupTo(String destPath) {
    _checkOpen();
    _db.execute('VACUUM INTO ?', [destPath]);
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final s in _all) {
      s.close();
    }
    // Fold the WAL back into the main file so a copied .db is complete.
    try {
      _db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    } on SqliteException {
      // Another connection may hold the WAL; it is still consistent.
    }
    _db.close();
  }
}
