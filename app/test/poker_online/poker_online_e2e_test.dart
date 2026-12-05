// Online poker end to end against the real server running in process: the
// app opens the poker friends hub, creates a 4-seat room, starts with 3
// bots, and plays through a hand by tapping the table's buttons (and
// Continue on the result), until the next hand is dealt.
@Timeout(Duration(minutes: 4))
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Card;
import 'package:twentynine/src/app.dart';
import 'package:twentynine/src/online/online_providers.dart';
import 'package:twentynine/src/online/online_room_controller.dart';
import 'package:twentynine/src/online/online_store.dart';
import 'package:twentynine/src/online/protocol.dart';
import 'package:twentynine/src/online/room_socket.dart';
import 'package:twentynine/src/persistence/local_store.dart';
import 'package:twentynine/src/poker/ui/poker_table_screen.dart';
import 'package:twentynine/src/ui/friends/friends_providers.dart';

import '../friends/friends_support.dart';
import '../online/support/local_server.dart';
import '../test_helpers.dart';

// The app runs in fake time, the server and sockets in real time: waits are
// bounded by real time, and every app-side timeout is far longer than the
// fake time the test pumps (see test/friends/friends_online_test.dart).
const _realBudget = Duration(seconds: 90);

void main() {
  testWidgets('create a 4-seat poker room, start with bots, play a hand', (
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
              resendAfter: Duration(minutes: 2),
              requestTimeout: Duration(minutes: 2),
              connectTimeout: Duration(minutes: 2),
            ),
          ),
          roomSocketFactoryProvider.overrideWith(
            (ref) =>
                (resume) => RoomSocket(
                  url: server.wsUri,
                  tokens: ref.read(tokenSourceProvider),
                  appVersion: '1.0.0+1',
                  displayName: () => 'Rahul',
                  resume: resume,
                  backoff: const BackoffPolicy(
                    initial: Duration(milliseconds: 40),
                    max: Duration(milliseconds: 300),
                  ),
                  helloTimeout: const Duration(minutes: 2),
                  pingInterval: const Duration(minutes: 2),
                  games: supportedGames,
                ),
          ),
          inviteSharerProvider.overrideWithValue((_, _) async {}),
        ],
        child: const TwentyNineApp(),
      ),
    );
    await tester.pump();

    OnlineRoomState app() =>
        ProviderScope.containerOf(tester.element(find.byType(Scaffold).first))
            .read(onlineRoomProvider);

    Future<void> pumpUntil(bool Function() done, String what) async {
      final watch = Stopwatch()..start();
      while (watch.elapsed < _realBudget) {
        if (done()) return;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 1));
      }
      fail(
        'Timed out waiting for $what (${app().connection}, '
        'room ${app().room?.status}, hand ${app().poker?.view.handNumber}, '
        'at ${locationOf(tester)})',
      );
    }

    Future<void> tapKey(String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    routerOf(tester).go('/poker');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tapKey('poker-play-friends');
    await pumpUntil(() => locationOf(tester) == '/poker/friends', 'the hub');
    await pumpUntil(() => app().online, 'online');

    await tester.tap(find.text('Create a room'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tapKey('poker-seats-minus');
    await tapKey('poker-seats-minus');
    await tapKey('bots-easy');
    await tapKey('poker-create-confirm');
    await pumpUntil(
      () => locationOf(tester).startsWith('/proom/'),
      'the poker lobby',
    );
    await pumpUntil(() => app().room?.seatCount == 4, 'the room');
    final code = app().room!.code;
    expect(app().room!.isPoker, isTrue);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('1 of 4 seats taken'), findsOneWidget);

    await tapKey('start-match');
    expect(find.text('Start with 3 bots?'), findsOneWidget);
    await tapKey('bots-start-confirm');
    await pumpUntil(
      () =>
          locationOf(tester) == '/proom/$code/table' &&
          find.byType(PokerTableScreen).evaluate().isNotEmpty,
      'the table',
    );
    await pumpUntil(() => app().poker != null, 'the first poker state');
    expect(app().poker!.view.seats, 4);

    // Play hand 1 through the buttons: check, else call, else fold; then
    // Continue on its result, until hand 2 is dealt.
    var moves = 0;
    var results = 0;
    final watch = Stopwatch()..start();
    while ((app().poker?.view.handNumber ?? 0) < 2 ||
        app().pokerResults.isNotEmpty) {
      if (watch.elapsed > _realBudget) {
        fail('hand 1 never finished (moves $moves, results $results)');
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 1));
      final cont = find.byKey(const ValueKey('poker-result-continue'));
      if (cont.hitTestable().evaluate().isNotEmpty) {
        results++;
        await tester.tap(cont);
        await tester.pump();
        continue;
      }
      if (app().pokerLegal.isEmpty) continue;
      for (final k in [
        'poker-action-check',
        'poker-action-call',
        'poker-action-fold',
      ]) {
        final f = find.byKey(ValueKey(k)).hitTestable();
        if (f.evaluate().isEmpty) continue;
        moves++;
        await tester.tap(f);
        await tester.pump();
        break;
      }
    }
    expect(app().poker!.view.handNumber, greaterThanOrEqualTo(2));
    // Hand 1's result showed (Continue), unless the 60 ms test pause had
    // already ended on my turn (then the table drops it as stale).
    expect(moves + results, greaterThanOrEqualTo(1));
    expect(locationOf(tester), '/proom/$code/table');
    // The server checked every frame it sent for leaks.
    expect(server.auditor.violations, isEmpty);

    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(server.stop);
    await tester.pump(const Duration(seconds: 1));
  });
}
