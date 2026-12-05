// The game picker and the game hubs: navigation, Back, resume and rejoin,
// the poker hook's routes and params, and the app name.
import 'dart:io';

import 'package:engine_29/engine_29.dart' hide Card;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/online/online_store.dart';
import 'package:twentynine/src/ui/hub/poker_hook.dart';

import '../friends/friends_support.dart';
import '../test_helpers.dart';
import '../ui_states.dart';

final _room = ActiveRoom(
  roomId: 'r_test',
  roomCode: '482913',
  seat: 0,
  serverUrl: 'ws://10.0.2.2:8080/ws',
  joinedAt: DateTime(2026),
);

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(ValueKey(key)));
  await tester.pumpAndSettle();
}

/// The Android system back button.
Future<void> systemBack(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await tester.pumpAndSettle();
}

void expectPicker(WidgetTester tester) {
  expect(locationOf(tester), '/');
  expect(find.byKey(const ValueKey('game-29')), findsOneWidget);
  expect(find.byKey(const ValueKey('game-poker')), findsOneWidget);
}

void main() {
  group('app name', () {
    testWidgets('the app title is "Card Games"', (tester) async {
      await FriendsHarness().pump(tester);
      final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(app.title, 'Card Games');
      expect(find.text('Card Games'), findsOneWidget);
    });

    test('the Android label is "Card Games"', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml')
          .readAsStringSync();
      expect(manifest, contains('android:label="Card Games"'));
    });
  });

  group('picker', () {
    testWidgets('opens first, with nothing to resume', (tester) async {
      await FriendsHarness().pump(tester);
      expectPicker(tester);
      expect(find.text('Continue 29'), findsNothing);
      expect(find.byKey(const ValueKey('rejoin-room')), findsNothing);
      // The 29 buttons live in the 29 hub.
      expect(find.text('New match vs bots'), findsNothing);
    });

    testWidgets('the 29 tile opens the 29 hub; Back returns', (tester) async {
      await FriendsHarness().pump(tester);
      await tapKey(tester, 'game-29');
      expect(locationOf(tester), '/29');
      for (final label in [
        'New match vs bots',
        'Play with friends',
        'Rules',
        'Stats',
        'Settings',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      await tapKey(tester, 'hub-back');
      expectPicker(tester);
      // The system back button too.
      await tapKey(tester, 'game-29');
      await systemBack(tester);
      expectPicker(tester);
    });

    testWidgets('the Poker tile opens the poker hub; Back returns', (
      tester,
    ) async {
      await FriendsHarness().pump(tester);
      await tapKey(tester, 'game-poker');
      expect(locationOf(tester), PokerRoutes.hub);
      expect(find.text('Poker'), findsOneWidget);
      expect(find.text('Play with bots'), findsOneWidget);
      expect(find.text('Play with friends'), findsOneWidget);
      expect(find.text('Rules'), findsOneWidget);
      await tapKey(tester, 'hub-back');
      expectPicker(tester);
      await tapKey(tester, 'game-poker');
      await systemBack(tester);
      expectPicker(tester);
    });

    testWidgets('the 29 hub opened directly still goes back to the picker', (
      tester,
    ) async {
      await FriendsHarness().pump(tester);
      await goTo(tester, '/29');
      await tapKey(tester, 'hub-back');
      expectPicker(tester);
    });
  });

  group('resume and rejoin', () {
    testWidgets('Rejoin and Continue sit above the tiles; Rejoin first', (
      tester,
    ) async {
      await FriendsHarness(
        activeRoom: _room,
        initialMatch: saved(southAuction()),
      ).pump(tester);
      await tester.pumpAndSettle();
      expectPicker(tester);
      final rejoin = find.byKey(const ValueKey('rejoin-room'));
      final cont = find.text('Continue 29');
      expect(rejoin, findsOneWidget);
      expect(cont, findsOneWidget);
      final top29 = tester.getTopLeft(find.byKey(const ValueKey('game-29')));
      expect(
        tester.getTopLeft(rejoin).dy,
        lessThan(tester.getTopLeft(cont).dy),
      );
      expect(tester.getBottomLeft(cont).dy, lessThanOrEqualTo(top29.dy));
    });

    testWidgets('Continue on the picker opens the saved 29 match', (
      tester,
    ) async {
      final h = FriendsHarness(initialMatch: saved(southAuction()));
      await h.pump(tester);
      // No online room: the saved match opens straight on the table.
      expect(locationOf(tester), '/table');
      await goTo(tester, '/');
      await tester.tap(find.text('Continue 29'));
      await tester.pumpAndSettle();
      expect(locationOf(tester), '/table');
      expect(find.textContaining('Hand 1'), findsOneWidget);
    });

    testWidgets('Continue in the 29 hub opens the saved match', (tester) async {
      final h = FriendsHarness(
        activeRoom: _room,
        initialMatch: saved(southAuction()),
      );
      await h.pump(tester);
      await tapKey(tester, 'game-29');
      await tester.tap(find.text('Continue match'));
      await tester.pumpAndSettle();
      expect(locationOf(tester), '/table');
    });

    testWidgets('Rejoin on the picker opens the room', (tester) async {
      final h = FriendsHarness(activeRoom: _room);
      h.fake.roomOnSuccess = roomWith();
      await h.pump(tester);
      await tester.pumpAndSettle();
      expectPicker(tester);
      await tester.tap(find.text('Rejoin room 482 913'));
      await tester.pump();
      await tester.pump();
      expect(locationOf(tester), '/room/482913');
      expect(h.fake.calls, contains('connect'));
    });

    testWidgets('a finished, seen match leaves nothing to continue', (
      tester,
    ) async {
      var s = Engine.newMatch(matchSeed: 4, firstDealer: Seats.west);
      for (var i = 0; i < 20000 && s.phase != Phase.matchEnd; i++) {
        s = step(s);
      }
      await FriendsHarness(
        initialMatch: saved(s, acknowledgedHand: s.lastHandResult!.handNumber),
      ).pump(tester);
      await tester.pumpAndSettle();
      expectPicker(tester);
      expect(find.text('Continue 29'), findsNothing);
    });
  });

  group('poker hub', () {
    Future<void> openBots(WidgetTester tester) async {
      await FriendsHarness().pump(tester);
      await tapKey(tester, 'game-poker');
      await tapKey(tester, 'poker-play-bots');
    }

    /// Leaves a poker table for the hub (its bots stop).
    Future<void> leaveTable(WidgetTester tester) async {
      await tapKey(tester, 'poker-back');
      expect(locationOf(tester), PokerRoutes.hub);
    }

    testWidgets('Play with bots asks only for the level (6 players)', (
      tester,
    ) async {
      await openBots(tester);
      expect(find.text('6 players: you and 5 bots.'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      await tapKey(tester, 'poker-difficulty-easy');
      // The launcher starts the match, then the table replaces it.
      expect(locationOf(tester), PokerRoutes.table);
      expect(find.byKey(const ValueKey('poker-board')), findsOneWidget);
      for (var s = 0; s < 6; s++) {
        expect(find.byKey(ValueKey('poker-plate-$s')), findsOneWidget);
      }
      expect(find.textContaining('Easy bots'), findsOneWidget);
      // Back: the poker hub (now offering Continue poker), then the picker.
      await leaveTable(tester);
      expect(find.byKey(const ValueKey('continue-poker')), findsOneWidget);
      await tapKey(tester, 'hub-back');
      expectPicker(tester);
      expect(find.byKey(const ValueKey('continue-poker')), findsOneWidget);
    });

    testWidgets('Hard opens a Hard table', (tester) async {
      await openBots(tester);
      await tapKey(tester, 'poker-difficulty-hard');
      expect(locationOf(tester), PokerRoutes.table);
      expect(find.textContaining('Hard bots'), findsOneWidget);
      await leaveTable(tester);
    });

    testWidgets('cancelling the bots dialog stays on the hub', (tester) async {
      await openBots(tester);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(locationOf(tester), PokerRoutes.hub);
      expect(find.text('6 players: you and 5 bots.'), findsNothing);
    });

    testWidgets('Play with friends and Rules open their routes', (
      tester,
    ) async {
      await FriendsHarness().pump(tester);
      await tapKey(tester, 'game-poker');
      await tapKey(tester, 'poker-play-friends');
      expect(locationOf(tester), PokerRoutes.friends);
      expect(find.text('Poker with friends'), findsOneWidget);
      await systemBack(tester);
      expect(locationOf(tester), PokerRoutes.hub);
      await tapKey(tester, 'poker-rules');
      expect(locationOf(tester), PokerRoutes.rules);
      expect(find.text('Poker rules'), findsOneWidget);
      await tapKey(tester, 'hub-back');
      expect(locationOf(tester), PokerRoutes.hub);
    });
  });

  group('PokerTableArgs', () {
    test('location round-trips through the path params', () {
      for (final d in PokerDifficulty.values) {
        for (var n = 2; n <= 6; n++) {
          final a = PokerTableArgs(difficulty: d, seats: n);
          expect(a.location, '/poker/table/${d.name}/$n');
          expect(
            PokerTableArgs.fromParams({'difficulty': d.name, 'seats': '$n'}),
            a,
          );
        }
      }
    });

    test('missing or bad params fall back to Easy and 6 seats', () {
      expect(PokerTableArgs.fromParams(const {}), const PokerTableArgs());
      expect(
        PokerTableArgs.fromParams(const {'difficulty': 'insane', 'seats': 'x'}),
        const PokerTableArgs(difficulty: PokerDifficulty.easy, seats: 6),
      );
      expect(PokerTableArgs.fromParams(const {'seats': '1'}).seats, 2);
      expect(PokerTableArgs.fromParams(const {'seats': '9'}).seats, 6);
    });

    testWidgets('the table route reads its params from the location', (
      tester,
    ) async {
      await FriendsHarness().pump(tester);
      await goTo(tester, '/poker/table/hard/4');
      expect(locationOf(tester), PokerRoutes.table);
      expect(find.textContaining('Hard bots'), findsOneWidget);
      expect(find.byKey(const ValueKey('poker-plate-3')), findsOneWidget);
      expect(find.byKey(const ValueKey('poker-plate-4')), findsNothing);
      await tapKey(tester, 'poker-back');
      expect(locationOf(tester), PokerRoutes.hub);
    });
  });
}
