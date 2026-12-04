import 'package:cardgame_server/cardgame_server.dart';
import 'package:test/test.dart';

import 'room_store_contract.dart';

void main() {
  runRoomStoreContract('InMemoryRoomStore', () async => InMemoryRoomStore());

  test('injected failures leave the store unchanged', () async {
    final s = InMemoryRoomStore();
    const r1 = StoredRoom(
        roomId: 'r1',
        code: '111111',
        status: 'lobby',
        revision: 1,
        memberUids: [],
        snapshot: {},
        updatedAtMs: 0,
        expireAtMs: 1);
    await s.insertRoom(r1);
    const r2 = StoredRoom(
        roomId: 'r1',
        code: '111111',
        status: 'lobby',
        revision: 2,
        memberUids: [],
        snapshot: {'x': 1},
        updatedAtMs: 0,
        expireAtMs: 1);
    s.failNextCommits(1);
    await expectLater(
        () => s.commit(const RoomCommit(room: r2, expectedRevision: 1)),
        throwsA(isA<StoreUnavailableException>()));
    expect((await s.loadRoom('r1'))!.revision, 1);
    s.failNextCommits(1, conflict: true);
    await expectLater(
        () => s.commit(const RoomCommit(room: r2, expectedRevision: 1)),
        throwsA(isA<StoreConflictException>()));
    await s.commit(const RoomCommit(room: r2, expectedRevision: 1));
    expect((await s.loadRoom('r1'))!.snapshot, {'x': 1});
    expect(s.commitCount, 1);
  });
}
