import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:cardgame_server/cardgame_server.dart';
import 'package:cardgame_server/testing.dart';
import 'package:engine_29/engine_29.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'room_store_contract.dart';

late Directory _tmp;
int _n = 0;
String _freshPath() => '${_tmp.path}${Platform.pathSeparator}db${_n++}.sqlite';

StoredRoom _row(String id, String code,
        {int rev = 1,
        String status = 'lobby',
        List<String> members = const ['u1'],
        int expire = 10000,
        Map<String, Object?>? snap}) =>
    StoredRoom(
      roomId: id,
      code: code,
      status: status,
      revision: rev,
      memberUids: members,
      snapshot: snap ?? {'n': rev},
      updatedAtMs: rev,
      expireAtMs: expire,
    );

CommittedAction _act(String id, int rev) => CommittedAction(
      roomId: id,
      revision: rev,
      matchNo: 1,
      stateVersion: rev - 1,
      seat: 0,
      actionId: 'a$rev-xxxxxx',
      source: 'human',
      move: const {'type': 'pass'},
      atMs: rev,
    );

SqliteException _ioError() => SqliteException(
    extendedResultCode: SqlError.SQLITE_IOERR, message: 'disk I/O error');

void main() {
  setUpAll(() async {
    _tmp = await Directory.systemTemp.createTemp('cardgame_sqlite_');
  });
  tearDownAll(() async {
    try {
      await _tmp.delete(recursive: true);
    } on FileSystemException {
      // Windows may hold a handle briefly; the OS cleans temp later.
    }
  });

  runRoomStoreContract(
      'SqliteRoomStore', () async => SqliteRoomStore.open(_freshPath()));
  runRoomStoreContract('SqliteRoomStore (:memory:)',
      () async => SqliteRoomStore.open(':memory:'));

  group('SqliteRoomStore setup', () {
    test('WAL, pragmas and schema migrations; reopen keeps data', () async {
      final path = _freshPath();
      final s = SqliteRoomStore.open(path);
      expect(s.appliedMigrations,
          [for (var v = 1; v <= sqliteSchemaVersion; v++) v]);
      await s.insertRoom(_row('r1', '111111', members: ['b', 'a']));
      await s.close();

      final raw = sqlite3.open(path);
      expect(raw.select('PRAGMA journal_mode').first.values.first, 'wal');
      raw.close();

      final s2 = await openSqliteStore(path) as SqliteRoomStore;
      expect(s2.appliedMigrations.length, sqliteSchemaVersion,
          reason: 'migrations are not re-applied');
      final r = (await s2.loadRoom('r1'))!;
      expect(r.memberUids, ['b', 'a'], reason: 'member order is kept');
      expect(await s2.findOpenRoomForUid('a'), 'r1');
      await s2.close();
    });

    test('refuses a database from a newer server', () async {
      final path = _freshPath();
      await SqliteRoomStore.open(path).close();
      final raw = sqlite3.open(path);
      raw.execute('INSERT INTO schema_migrations VALUES (999, 0)');
      raw.close();
      expect(() => SqliteRoomStore.open(path), throwsStateError);
    });

    test('operations after close throw', () async {
      final s = SqliteRoomStore.open(_freshPath());
      await s.close();
      await s.close(); // idempotent
      expect(() => s.loadRoom('r1'), throwsStateError);
    });

    test('backupTo writes a consistent copy that opens as a store', () async {
      final s = SqliteRoomStore.open(_freshPath());
      await s.insertRoom(_row('r1', '111111'));
      await s.commit(RoomCommit(
          room: _row('r1', '111111', rev: 2),
          expectedRevision: 1,
          action: _act('r1', 2)));
      final copy = _freshPath();
      s.backupTo(copy);
      await s.close();
      final b = SqliteRoomStore.open(copy);
      expect((await b.loadRoom('r1'))!.revision, 2);
      expect((await b.loadActions('r1')).length, 1);
      await b.close();
    });
  });

  group('SqliteRoomStore conflicts and failures', () {
    test('stale revision from a second connection → conflict, nothing written',
        () async {
      final path = _freshPath();
      final a = SqliteRoomStore.open(path);
      final b = SqliteRoomStore.open(path);
      await a.insertRoom(_row('r1', '111111'));
      await a.commit(RoomCommit(
          room: _row('r1', '111111', rev: 2),
          expectedRevision: 1,
          action: _act('r1', 2)));
      // b read revision 1 before a's commit and now tries to write rev 2.
      await expectLater(
          () => b.commit(RoomCommit(
              room: _row('r1', '111111', rev: 2, snap: {'n': 'b'}),
              expectedRevision: 1,
              action: _act('r1', 2))),
          throwsA(isA<StoreConflictException>()));
      await expectLater(
          () => b.commit(RoomCommit(
              room: _row('nope', '333333', rev: 2), expectedRevision: 1)),
          throwsA(isA<StoreConflictException>()));
      final r = (await b.loadRoom('r1'))!;
      expect(r.snapshot, {'n': 2});
      expect((await b.loadActions('r1')).length, 1);
      // A commit whose new revision is not expected+1 is a caller bug.
      expect(
          () => a.commit(RoomCommit(
              room: _row('r1', '111111', rev: 9), expectedRevision: 2)),
          throwsArgumentError);
      await a.close();
      await b.close();
    });

    test('commit that would reuse an open code → CodeTaken, unchanged',
        () async {
      final s = SqliteRoomStore.open(_freshPath());
      await s.insertRoom(_row('r1', '111111'));
      await s.insertRoom(_row('r2', '222222'));
      await expectLater(
          () => s.commit(RoomCommit(
              room: _row('r2', '111111', rev: 2), expectedRevision: 1)),
          throwsA(isA<CodeTakenException>()));
      expect((await s.loadRoom('r2'))!.revision, 1);
      expect((await s.loadRoom('r2'))!.code, '222222');
      await s.close();
    });

    test('a failure at any point inside the transaction writes nothing',
        () async {
      final path = _freshPath();
      final s = SqliteRoomStore.open(path);
      await s.insertRoom(_row('r1', '111111', members: ['a']));
      for (final point in SqliteFaultPoint.values) {
        for (final transient in [true, false]) {
          s.faultHook = (p) {
            if (p != point) return;
            if (transient) throw _ioError();
            throw StateError('crash at $p');
          };
          await expectLater(
              () => s.commit(RoomCommit(
                  room: _row('r1', '111111', rev: 2, members: ['z']),
                  expectedRevision: 1,
                  action: _act('r1', 2))),
              throwsA(transient
                  ? isA<StoreUnavailableException>()
                  : isA<StateError>()),
              reason: '$point');
          await expectLater(
              () => s.insertRoom(_row('r9', '999999', members: ['q'])),
              throwsA(transient
                  ? isA<StoreUnavailableException>()
                  : isA<StateError>()),
              reason: '$point');
          s.faultHook = null;
          final r = (await s.loadRoom('r1'))!;
          expect(r.revision, 1, reason: '$point');
          expect(r.memberUids, ['a']);
          expect(await s.findOpenRoomForUid('a'), 'r1');
          expect(await s.findOpenRoomForUid('z'), isNull);
          expect(await s.loadActions('r1'), isEmpty);
          expect(await s.loadRoom('r9'), isNull);
          expect(await s.findOpenRoomForUid('q'), isNull);
        }
      }
      // The connection is still usable, and a reopen sees the same state.
      await s.commit(RoomCommit(
          room: _row('r1', '111111', rev: 2, members: ['z']),
          expectedRevision: 1,
          action: _act('r1', 2)));
      expect(s.commitCount, 1);
      await s.close();
      final s2 = SqliteRoomStore.open(path);
      expect((await s2.loadRoom('r1'))!.revision, 2);
      expect((await s2.loadActions('r1')).single.revision, 2);
      expect(await s2.findOpenRoomForUid('z'), 'r1');
      await s2.close();
    });

    test('failNextCommits mirrors the in-memory store', () async {
      final s = SqliteRoomStore.open(_freshPath());
      await s.insertRoom(_row('r1', '111111'));
      final c =
          RoomCommit(room: _row('r1', '111111', rev: 2), expectedRevision: 1);
      s.failNextCommits(1);
      await expectLater(
          () => s.commit(c), throwsA(isA<StoreUnavailableException>()));
      s.failNextCommits(1, conflict: true);
      await expectLater(
          () => s.commit(c), throwsA(isA<StoreConflictException>()));
      await s.commit(c);
      expect((await s.loadRoom('r1'))!.revision, 2);
      await s.close();
    });

    test(
        'SQLITE_BUSY (another connection holds the write lock) → '
        'StoreUnavailable, nothing written, retry succeeds', () async {
      final path = _freshPath();
      final s = SqliteRoomStore.open(path,
          busyTimeout: const Duration(milliseconds: 50));
      await s.insertRoom(_row('r1', '111111'));
      final other = sqlite3.open(path);
      other.execute('PRAGMA busy_timeout = 0');
      other.execute('BEGIN IMMEDIATE');
      final c = RoomCommit(
          room: _row('r1', '111111', rev: 2),
          expectedRevision: 1,
          action: _act('r1', 2));
      await expectLater(
          () => s.commit(c), throwsA(isA<StoreUnavailableException>()));
      await expectLater(() => s.insertRoom(_row('r2', '222222')),
          throwsA(isA<StoreUnavailableException>()));
      await expectLater(() => s.purgeExpired(1 << 50),
          throwsA(isA<StoreUnavailableException>()));
      // Readers are not blocked by a writer in WAL mode.
      expect((await s.loadRoom('r1'))!.revision, 1);
      other.execute('ROLLBACK');
      other.close();
      await s.commit(c);
      expect((await s.loadRoom('r1'))!.revision, 2);
      expect((await s.loadActions('r1')).length, 1);
      await s.close();
    });
  });

  group('SqliteRoomStore purge', () {
    test('purgeExpired deletes rooms, members and action logs; frees codes',
        () async {
      final path = _freshPath();
      final s = SqliteRoomStore.open(path);
      await s.insertRoom(_row('r1', '111111', members: ['a'], expire: 100));
      await s.insertRoom(_row('r2', '222222', members: ['b'], expire: 200));
      await s.insertRoom(_row('r3', '333333', members: ['c'], expire: 900));
      for (final id in ['r1', 'r2', 'r3']) {
        await s.commit(RoomCommit(
            room:
                _row(id, {'r1': '111111', 'r2': '222222', 'r3': '333333'}[id]!,
                    rev: 2,
                    members: [
                      {'r1': 'a', 'r2': 'b', 'r3': 'c'}[id]!
                    ],
                    expire: {'r1': 100, 'r2': 200, 'r3': 900}[id]!),
            expectedRevision: 1,
            action: _act(id, 2)));
      }
      expect(await s.purgeExpired(99), 0);
      expect(await s.purgeExpired(200), 2);
      for (final id in ['r1', 'r2']) {
        expect(await s.loadRoom(id), isNull);
        expect(await s.loadActions(id), isEmpty);
      }
      expect(await s.findOpenRoomForUid('a'), isNull);
      expect(await s.findOpenRoomByCode('111111'), isNull);
      expect((await s.loadActions('r3')).length, 1);
      expect(await s.findOpenRoomForUid('c'), 'r3');
      // The purged code and roomId can be used again.
      await s.insertRoom(_row('r1', '111111', members: ['a']));
      expect(await s.findOpenRoomForUid('a'), 'r1');
      expect(await s.loadActions('r1'), isEmpty);
      await s.close();

      final raw = sqlite3.open(path);
      expect(
          raw
              .select(
                  "SELECT COUNT(*) AS n FROM room_actions WHERE room_id = 'r2'")
              .first['n'],
          0);
      expect(
          raw
              .select(
                  "SELECT COUNT(*) AS n FROM room_members WHERE room_id = 'r2'")
              .first['n'],
          0);
      raw.close();
    });
  });

  group('SqliteRoomStore concurrency', () {
    test('two connections, same expected revision: exactly one wins', () async {
      final path = _freshPath();
      final a = SqliteRoomStore.open(path);
      final b = SqliteRoomStore.open(path);
      await a.insertRoom(_row('r1', '111111'));
      final results = await Future.wait([
        for (final (s, tag) in [(a, 'a'), (b, 'b')])
          s
              .commit(RoomCommit(
                  room: _row('r1', '111111', rev: 2, snap: {'by': tag}),
                  expectedRevision: 1,
                  action: _act('r1', 2)))
              .then<Object>((_) => tag, onError: (Object e) => e),
      ]);
      expect(results.whereType<String>().length, 1);
      expect(results.whereType<StoreConflictException>().length, 1);
      final winner = results.whereType<String>().single;
      expect((await b.loadRoom('r1'))!.snapshot, {'by': winner});
      expect((await a.loadActions('r1')).length, 1);
      await a.close();
      await b.close();
    });

    test('8 isolates race on one revision: exactly one wins, log has one row',
        () async {
      final path = _freshPath();
      final s = SqliteRoomStore.open(path);
      await s.insertRoom(_row('r1', '111111'));
      await s.close();
      for (var round = 0; round < 3; round++) {
        final expected = round + 1;
        final results = await Future.wait([
          for (var i = 0; i < 8; i++)
            Isolate.run(() async {
              // A generous busy_timeout: on a loaded machine eight serial
              // fsyncs can take seconds; lock waits must still not surface.
              final st = SqliteRoomStore.open(path,
                  busyTimeout: const Duration(seconds: 60));
              try {
                await st.commit(RoomCommit(
                    room: _row('r1', '111111',
                        rev: expected + 1, snap: {'by': i}),
                    expectedRevision: expected,
                    action: _act('r1', expected + 1)));
                return 'won:$i';
              } on StoreConflictException {
                return 'conflict';
              } on StoreUnavailableException {
                return 'busy';
              } finally {
                await st.close();
              }
            }),
        ]);
        final won = results.where((r) => r.startsWith('won')).toList();
        expect(won.length, 1, reason: 'round $round: $results');
        expect(results.where((r) => r == 'busy'), isEmpty,
            reason: 'busy_timeout absorbs lock waits');
        final check = SqliteRoomStore.open(path);
        final row = (await check.loadRoom('r1'))!;
        expect(row.revision, expected + 1);
        expect(row.snapshot['by'], int.parse(won.single.substring(4)));
        expect((await check.loadActions('r1')).length, round + 1);
        await check.close();
      }
    });
  });

  group('restart and resume', () {
    test(
        'a match continues after the DB is closed and reopened, with the '
        'same result as an uninterrupted run', () async {
      final straight = await _playMatch(_freshPath(), restartAtVersion: null);
      final resumed = await _playMatch(_freshPath(), restartAtVersion: 37);
      expect(resumed.restartedAt, greaterThanOrEqualTo(37));
      expect(resumed.restartedAt, lessThan(straight.finalVersion));
      expect(resumed.finalVersion, straight.finalVersion);
      expect(resumed.log, straight.log);
      expect(resumed.finalState, straight.finalState);
      expect(resumed.teamWins, straight.teamWins);
    });
  });
}

/// Moves are `legal.first` (deterministic across a restart); the first
/// `nextInt(1 << 30)` (SimClient's action-id tag) returns [tag], so a
/// resumed client never reuses an earlier actionId.
class _DetRandom implements Random {
  _DetRandom(this.tag);
  final int tag;
  @override
  int nextInt(int max) => max == 1 << 30 ? tag : 0;
  @override
  double nextDouble() => 0.999;
  @override
  bool nextBool() => false;
}

class _Outcome {
  _Outcome(this.finalVersion, this.log, this.finalState, this.teamWins,
      this.restartedAt);
  final int finalVersion;
  final List<String> log;
  final String finalState;
  final List<int> teamWins;
  final int? restartedAt;
}

/// 1 human (u0, seat 0) + 3 bots, on a SQLite store at [path]. If
/// [restartAtVersion] is set, the whole server (store, registry, clock,
/// client) is thrown away once the match reaches that version and rebuilt
/// from the reopened database file.
Future<_Outcome> _playMatch(String path, {int? restartAtVersion}) async {
  const seed = 4242;
  var clock = FakeClock();
  var store = SqliteRoomStore.open(path);
  RoomRegistry newRegistry(int idSeed) => RoomRegistry(
        store: store,
        bots: InlineBotRunner(botFor: fastTestBot),
        clock: clock,
        config: ServerConfig.test,
        ids: IdGenerator(Random(idSeed)),
      );
  SimClient newClient(RoomRegistry reg, int tag) => SimClient(
      uid: 'u0',
      name: 'Player0',
      registry: reg,
      clock: clock,
      rng: _DetRandom(tag));

  var registry = newRegistry(seed);
  var client = newClient(registry, 1);
  await client.hello();
  await client
      .send(const CreateRoom(rid: 'c', botDifficulty: BotDifficulty.easy));
  await client.send(const Start(rid: 'go'));
  final roomId = registry.actors.single.roomId;

  MatchState state() => registry.actors.single.room.match!.state;
  Future<void> runUntil(bool Function() done) => drive(
      clock: clock,
      actors: () => registry.actors,
      clients: [client],
      done: done);

  int? restartedAt;
  if (restartAtVersion != null) {
    await runUntil(() => state().stateVersion >= restartAtVersion);
    final v = state().stateVersion;
    restartedAt = v;
    expect(state().phase, isNot(Phase.matchEnd));
    final commitsBefore = store.commitCount;
    expect(commitsBefore, greaterThan(0));

    // "Crash": drop everything in memory, close the database file.
    await store.close();
    clock = FakeClock(startMs: clock.nowMs() + 5000);
    store = SqliteRoomStore.open(path);
    registry = newRegistry(seed + 1000);
    expect(await registry.loadActiveRooms(), 1);
    expect(registry.actors.single.roomId, roomId);
    expect(state().stateVersion, v, reason: 'nothing lost');

    // The player reconnects to its room and sees the same version.
    client = newClient(registry, 2);
    await client.hello(roomId: roomId);
    expect(client.outbox.last<Welcome>()!.roomId, roomId);
    expect(client.outbox.last<StateMsg>()!.stateVersion, v);

    // A re-sent human action from before the restart is a duplicate.
    final lastHuman =
        (await store.loadActions(roomId)).lastWhere((a) => a.source == 'human');
    await client.send(ActionMsg(
        rid: 'resend',
        actionId: lastHuman.actionId,
        expectedVersion: lastHuman.stateVersion - 1,
        move: Move.fromJson(lastHuman.move)));
    final dup = client.outbox.last<ActionResult>()!;
    expect(dup.accepted, isTrue);
    expect(dup.duplicate, isTrue);
    expect(store.commitCount, 0, reason: 'duplicate is not re-applied');
  }

  await runUntil(() => state().phase == Phase.matchEnd);
  final s = state();
  final log = await store.loadActions(roomId);
  expect([
    for (final a in log) a.stateVersion
  ], [
    for (var v = 1; v <= s.stateVersion; v++) v
  ], reason: 'one logged action per version, no gaps across the restart');
  final out = _Outcome(
    s.stateVersion,
    [
      for (final a in log)
        '${a.matchNo}/${a.stateVersion}/${a.seat}/${a.source}/'
            '${jsonEncode(a.move)}'
    ],
    jsonEncode(s.toJson()),
    List.of(registry.actors.single.room.teamWins),
    restartedAt,
  );
  await store.close();
  return out;
}
