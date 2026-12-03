// app.dart wiring: bots run only while the table is shown and the app is in
// the foreground (GameController.setPaused).
import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/app.dart';
import 'package:twentynine/src/game/game_controller.dart';
import 'package:twentynine/src/persistence/local_store.dart';

import 'test_helpers.dart';

/// Records every [setPaused] call.
class _SpyController extends GameController {
  final calls = <bool>[];

  @override
  void setPaused(bool paused) {
    calls.add(paused);
    super.setPaused(paused);
  }
}

/// A match where South (the human) is on turn, so no bot moves.
MatchState _humanTurn() {
  var s = Engine.newMatch(matchSeed: 4, firstDealer: Seats.west);
  while (s.turn != Seats.south) {
    s = step(s, const MediumBot());
  }
  return s;
}

void main() {
  late _SpyController spy;

  Future<void> pumpApp(WidgetTester tester, {MatchState? match}) async {
    setScreen(tester, portrait);
    spy = _SpyController();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...testOverrides(
            MemoryLocalStore(),
            initial: match == null ? null : saved(match),
          ),
          gameProvider.overrideWith(() => spy),
        ],
        child: const TwentyNineApp(),
      ),
    );
    await tester.pump();
  }

  void go(WidgetTester tester, String path) {
    GoRouter.of(tester.element(find.byType(Scaffold).first)).go(path);
  }

  void lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
    for (final s in states) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  }

  testWidgets('Home pauses the bots; the table resumes them', (tester) async {
    await pumpApp(tester);
    expect(find.byType(TwentyNineApp), findsOneWidget);
    expect(spy.calls.last, isTrue, reason: 'no match: Home is shown');

    go(tester, '/table');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(spy.calls.last, isFalse);

    go(tester, '/');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(spy.calls.last, isTrue);
  });

  testWidgets('a resumed match opens on the table with bots running; going '
      'to the background pauses them', (tester) async {
    await pumpApp(tester, match: _humanTurn());
    expect(spy.calls.last, isFalse, reason: 'opened straight onto the table');

    lifecycle(tester, [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]);
    expect(spy.calls.last, isTrue);

    lifecycle(tester, [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    expect(spy.calls.last, isFalse);

    go(tester, '/rules');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(spy.calls.last, isTrue, reason: 'the table is not shown');
  });
}
