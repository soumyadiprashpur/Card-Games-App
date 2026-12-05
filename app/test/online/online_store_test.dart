import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twentynine/src/online/online_providers.dart';
import 'package:twentynine/src/online/online_store.dart';
import 'package:twentynine/src/online/protocol.dart' show OnlineGame;

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('online_'));
  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('identity and active room round-trip through files', () async {
    final store = FileOnlineStore(Directory('${dir.path}/online'));
    expect(await store.loadIdentity(), isNull);
    expect(await store.loadActiveRoom(), isNull);

    final id = OnlineIdentity.generate();
    expect(id.uid, matches(RegExp(r'^[0-9a-f-]{36}$')));
    await store.saveIdentity(id.withName('রাহুল Das'));
    final room = ActiveRoom(
      roomId: 'r_aaaaaaaaaaaaaaaaaaaa',
      roomCode: '482913',
      seat: 2,
      serverUrl: 'ws://10.0.2.2:8080/ws',
      joinedAt: DateTime.utc(2026, 12, 4, 10),
    );
    await store.saveActiveRoom(room);

    final again = FileOnlineStore(Directory('${dir.path}/online'));
    final loaded = await again.loadIdentity();
    expect(loaded!.uid, id.uid);
    expect(loaded.displayName, 'রাহুল Das');
    final r = await again.loadActiveRoom();
    expect(r!.toJson(), room.toJson());

    await again.clearActiveRoom();
    expect(await again.loadActiveRoom(), isNull);
    // No temporary files left behind.
    final names = Directory('${dir.path}/online')
        .listSync()
        .map((e) => e.uri.pathSegments.last)
        .toList();
    expect(names, ['identity.json']);
  });

  test('the active room keeps its game; poker seats up to 10', () async {
    final store = FileOnlineStore(dir);
    final poker = ActiveRoom(
      roomId: 'r_p',
      roomCode: '555123',
      seat: 7,
      serverUrl: 'ws://x/ws',
      joinedAt: DateTime.utc(2026),
      game: OnlineGame.poker,
    );
    expect(poker.toJson()['game'], 'poker');
    await store.saveActiveRoom(poker);
    final r = (await FileOnlineStore(dir).loadActiveRoom())!;
    expect(r.game, OnlineGame.poker);
    expect(r.seat, 7);
    expect(r.toJson(), poker.toJson());

    final tn = ActiveRoom(
      roomId: 'r_29',
      roomCode: '482913',
      seat: 3,
      serverUrl: 'ws://x/ws',
      joinedAt: DateTime.utc(2026),
      game: OnlineGame.twentyNine,
    );
    expect(tn.toJson()['game'], '29');
    await store.saveActiveRoom(tn);
    expect((await store.loadActiveRoom())!.game, OnlineGame.twentyNine);
  });

  test('an old save without the game loads with the game unknown', () async {
    // The shape written before ActiveRoom recorded the game.
    await File('${dir.path}/active_room.json').writeAsString(
      '{"roomId":"r_old","roomCode":"482913","seat":1,'
      '"serverUrl":"ws://x/ws","joinedAt":"2026-12-04T10:00:00.000Z"}',
    );
    final r = (await FileOnlineStore(dir).loadActiveRoom())!;
    expect(r.roomId, 'r_old');
    expect(r.roomCode, '482913');
    expect(r.seat, 1);
    expect(r.game, isNull);
    expect(r.toJson().containsKey('game'), isFalse);
    // An unrecognised game (a newer app's) is unknown too, not an error.
    expect(
      ActiveRoom.fromJson({
        'roomId': 'r',
        'roomCode': '111222',
        'serverUrl': 'ws://x',
        'game': 'rummy',
      })!.game,
      isNull,
    );
  });

  test('many saves in a row: the last one wins', () async {
    final store = FileOnlineStore(dir);
    await Future.wait([
      for (var i = 0; i < 20; i++)
        store.saveActiveRoom(
          ActiveRoom(
            roomId: 'r_$i',
            roomCode: '00000$i'.substring(0, 6),
            serverUrl: 'ws://x',
            joinedAt: DateTime.utc(2026),
          ),
        ),
    ]);
    expect((await store.loadActiveRoom())!.roomId, 'r_19');
  });

  test('corrupt or invalid files load as absent', () async {
    await File('${dir.path}/identity.json').writeAsString('{not json');
    await File('${dir.path}/active_room.json').writeAsString('{"roomId": 3}');
    final store = FileOnlineStore(dir);
    expect(await store.loadIdentity(), isNull);
    expect(await store.loadActiveRoom(), isNull);
    await File('${dir.path}/identity.json')
        .writeAsString('{"uid":"bad uid!","displayName":"Rahul"}');
    expect(await store.loadIdentity(), isNull);
    await File('${dir.path}/identity.json')
        .writeAsString('{"uid":"abc","displayName":"x"}');
    final id = await store.loadIdentity();
    expect(id!.uid, 'abc');
    expect(id.displayName, isNull); // Invalid name dropped.
  });

  test('display name rules', () {
    expect(validateDisplayName('Rahul'), isNull);
    expect(validateDisplayName('  Priya 2  '), isNull);
    expect(validateDisplayName('রাহুল'), isNull);
    expect(validateDisplayName('A'), isNotNull);
    expect(validateDisplayName('x' * 17), isNotNull);
    expect(validateDisplayName('Bad<name>'), isNotNull);
    expect(suggestedDisplayName('abc'), matches(RegExp(r'^Player \d{4}$')));
    expect(suggestedDisplayName('abc'), suggestedDisplayName('abc'));
  });

  test(
    'identityProvider creates and keeps a uid; names are validated',
    () async {
      final store = MemoryOnlineStore();
      final c = ProviderContainer(
        overrides: [onlineStoreProvider.overrideWithValue(store)],
      );
      addTearDown(c.dispose);
      final id = await c.read(identityProvider.future);
      expect(store.identity?.uid, id.uid);
      expect(id.displayName, isNull);
      final ctrl = c.read(identityProvider.notifier);
      expect(await ctrl.setDisplayName(' '), isNotNull);
      expect(await ctrl.setDisplayName('  Rahul '), isNull);
      expect(c.read(identityProvider).value!.displayName, 'Rahul');
      expect(store.identity!.displayName, 'Rahul');
      expect(store.identity!.uid, id.uid);
      expect(await c.read(tokenSourceProvider).token(), 'dev:${id.uid}');
    },
  );
}
