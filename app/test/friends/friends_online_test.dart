// The friends screens against the real server running in process: the app
// creates a room, a second (headless) client joins with the code and gets
// ready, the host starts, and the app moves to the online table.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/app.dart';
import 'package:twentynine/src/online/online_providers.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/online_store.dart';
import 'package:twentynine/src/online/room_socket.dart';
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/ui/friends/friends_providers.dart';
import 'package:twentynine/src/ui/table_screen.dart';

import '../online/support/local_server.dart';
import '../test_helpers.dart';
import 'friends_support.dart';

void main() {
  testWidgets('create, a friend joins by code, start: the table opens', (
    tester,
  ) async {
    final server = (await tester.runAsync(LocalServer.start))!;
    final store = MemoryOnlineStore(
      identity: const OnlineIdentity(uid: testUid, displayName: 'Rahul'),
    );
    setScreen(tester, portrait);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...testOverrides(MemoryLocalStore()),
          onlineStoreProvider.overrideWithValue(store),
          onlineServerUrlProvider.overrideWithValue(server.wsUri),
          onlineTimingsProvider.overrideWithValue(
            const OnlineTimings(
              resendAfter: Duration(milliseconds: 400),
              requestTimeout: Duration(seconds: 5),
              connectTimeout: Duration(seconds: 5),
            ),
          ),
          roomSocketFactoryProvider.overrideWith(
            (ref) => (resume) => RoomSocket(
              url: server.wsUri,
              tokens: ref.read(tokenSourceProvider),
              appVersion: '1.0.0+1',
              displayName: () => 'Rahul',
              resume: resume,
              backoff: const BackoffPolicy(
                initial: Duration(milliseconds: 40),
                max: Duration(milliseconds: 300),
              ),
              pingInterval: const Duration(seconds: 2),
            ),
          ),
          inviteSharerProvider.overrideWithValue((_, _) async {}),
        ],
        child: const TwentyNineApp(),
      ),
    );
    await tester.pump();

    OnlineRoomState app() => ProviderScope.containerOf(
      tester.element(find.byType(Scaffold).first),
    ).read(onlineRoomProvider);

    Future<void> pumpUntil(bool Function() done, String what) async {
      for (var i = 0; i < 600; i++) {
        if (done()) return;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 10));
      }
      fail('Timed out waiting for $what (${app().connection}, '
          'room ${app().room?.status}, at ${locationOf(tester)})');
    }

    await tester.tap(find.text('Play with friends'));
    await tester.pump();
    await pumpUntil(() => locationOf(tester) == '/friends', 'the hub');
    await pumpUntil(() => app().online, 'online');
    expect(find.text('Online'), findsOneWidget);

    await tester.tap(find.text('Create a room'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byKey(const ValueKey('bots-easy')));
    await tester.tap(find.text('Create room'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await pumpUntil(
      () => locationOf(tester).startsWith('/room/'),
      'the lobby',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final code = app().room!.code;
    expect(find.text('Room ${formatRoomCode(code)}'), findsOneWidget);
    expect(find.text('Waiting for players… 1 of 4'), findsOneWidget);

    // A friend joins with the code.
    final friend = TestClient.create(
      server,
      uid: 'friend-priya',
      name: 'Priya',
    );
    await tester.runAsync(() async {
      expect(await friend.ctrl.connect(), isNull);
      expect(await friend.ctrl.joinRoom(formatRoomCode(code)), isNull);
    });
    await pumpUntil(() => find.text('Priya').evaluate().isNotEmpty, 'Priya');
    expect(find.text('Waiting for players… 2 of 4'), findsOneWidget);
    expect(find.text('Partner'), findsOneWidget); // seated across from me
    expect(isEnabled(tester, buttonWith('Start match')), isFalse);

    await tester.runAsync(() async {
      expect(await friend.ctrl.setReady(true), isNull);
    });
    await pumpUntil(
      () => isEnabled(tester, buttonWith('Start match')),
      'Start enabled',
    );
    await tester.tap(find.text('Start match'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Start with 2 bots?'), findsOneWidget);
    await tester.tap(find.text('Start'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await pumpUntil(
      () =>
          locationOf(tester) == '/room/$code/table' &&
          find.byType(TableScreen).evaluate().isNotEmpty,
      'the table',
    );
    await pumpUntil(() => app().match != null, 'the first state');
    expect(app().playing, isTrue);

    // Tear down: unmount (closes the app's socket), then the rest.
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await friend.dispose();
      await server.stop();
    });
    await tester.pump(const Duration(seconds: 1));
  });
}
