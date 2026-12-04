import 'package:cardgame_server/cardgame_server.dart';
import 'package:test/test.dart';

/// The behaviour every [RoomStore] must have. S4 calls
/// `runRoomStoreContract('SqliteRoomStore', () async => ...)` from its own
/// test file so both stores are held to the same contract.
void runRoomStoreContract(String name, Future<RoomStore> Function() create) {
  group('$name contract', () {
    late RoomStore store;
    setUp(() async => store = await create());
    tearDown(() async => store.close());

    StoredRoom row(String id, String code,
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
          snapshot: snap ??
              {
                'n': rev,
                'nested': {
                  'list': [1, 2, 3]
                }
              },
          updatedAtMs: rev,
          expireAtMs: expire,
        );

    CommittedAction act(String id, int rev, int v) => CommittedAction(
          roomId: id,
          revision: rev,
          matchNo: 1,
          stateVersion: v,
          seat: 0,
          actionId: 'a$v-xxxxxx',
          source: 'human',
          move: {'type': 'pass'},
          atMs: v,
        );

    test('insert, load, copies are independent', () async {
      await store.insertRoom(row('r1', '111111'));
      final a = (await store.loadRoom('r1'))!;
      expect(a.revision, 1);
      expect(a.snapshot['nested'], {
        'list': [1, 2, 3]
      });
      a.snapshot['n'] = 99;
      a.memberUids.add('zzz');
      final b = (await store.loadRoom('r1'))!;
      expect(b.snapshot['n'], 1);
      expect(b.memberUids, ['u1']);
      expect(await store.loadRoom('nope'), isNull);
    });

    test('codes are unique among open rooms only', () async {
      await store.insertRoom(row('r1', '111111'));
      await expectLater(() => store.insertRoom(row('r2', '111111')),
          throwsA(isA<CodeTakenException>()));
      await expectLater(() => store.insertRoom(row('r1', '222222')),
          throwsA(isA<StoreConflictException>()));
      expect(await store.findOpenRoomByCode('111111'), 'r1');
      await store.commit(RoomCommit(
          room: row('r1', '111111', rev: 2, status: 'closed', members: []),
          expectedRevision: 1));
      expect(await store.findOpenRoomByCode('111111'), isNull);
      await store.insertRoom(row('r2', '111111'));
      expect(await store.findOpenRoomByCode('111111'), 'r2');
    });

    test('commit is conditional on the revision', () async {
      await store.insertRoom(row('r1', '111111'));
      await store.commit(RoomCommit(
          room: row('r1', '111111', rev: 2),
          expectedRevision: 1,
          action: act('r1', 2, 1)));
      await expectLater(
          () => store.commit(RoomCommit(
              room: row('r1', '111111', rev: 2),
              expectedRevision: 1,
              action: act('r1', 2, 1))),
          throwsA(isA<StoreConflictException>()));
      final r = (await store.loadRoom('r1'))!;
      expect(r.revision, 2);
      expect((await store.loadActions('r1')).length, 1,
          reason: 'loser wrote nothing');
    });

    test('commit writes snapshot and action together, in order', () async {
      await store.insertRoom(row('r1', '111111'));
      for (var rev = 2; rev <= 6; rev++) {
        await store.commit(RoomCommit(
            room: row('r1', '111111', rev: rev),
            expectedRevision: rev - 1,
            action: rev.isEven ? act('r1', rev, rev) : null));
      }
      final r = (await store.loadRoom('r1'))!;
      expect(r.revision, 6);
      expect(r.snapshot['n'], 6);
      final log = await store.loadActions('r1');
      expect([for (final a in log) a.revision], [2, 4, 6]);
      expect(log.first.move, {'type': 'pass'});
    });

    test('membership lookup and active list', () async {
      await store.insertRoom(row('r1', '111111', members: ['a', 'b']));
      await store.insertRoom(row('r2', '222222', members: ['c']));
      expect(await store.findOpenRoomForUid('b'), 'r1');
      expect(await store.findOpenRoomForUid('zz'), isNull);
      await store.commit(RoomCommit(
          room: row('r2', '222222', rev: 2, status: 'closed', members: ['c']),
          expectedRevision: 1));
      expect(await store.findOpenRoomForUid('c'), isNull);
      final active = await store.listActiveRooms();
      expect([for (final r in active) r.roomId], ['r1']);
    });

    test('purgeExpired deletes rooms and their logs', () async {
      await store.insertRoom(row('r1', '111111', expire: 100));
      await store.insertRoom(row('r2', '222222', expire: 500));
      await store.commit(RoomCommit(
          room: row('r1', '111111', rev: 2, expire: 100),
          expectedRevision: 1,
          action: act('r1', 2, 1)));
      expect(await store.purgeExpired(100), 1);
      expect(await store.loadRoom('r1'), isNull);
      expect(await store.loadActions('r1'), isEmpty);
      expect(await store.loadRoom('r2'), isNotNull);
    });
  });
}
