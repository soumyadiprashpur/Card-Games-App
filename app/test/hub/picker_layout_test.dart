// The game picker, the poker hub and its bots dialog at phone sizes with
// real (Roboto) text widths: nothing overflows, the tiles and buttons are
// whole and on screen without scrolling.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:twentynine/src/online/online_store.dart';

import '../friends/friends_support.dart';
import '../real_fonts.dart';
import '../test_helpers.dart';
import '../ui_states.dart';

const sizes = [
  Size(360, 580), // what a 360x640 phone leaves the app
  Size(360, 640),
  Size(412, 915),
  Size(700, 284), // what a 740x336 phone leaves the app
  Size(740, 336),
];

final _room = ActiveRoom(
  roomId: 'r',
  roomCode: '482913',
  serverUrl: 'ws://x/ws',
  joinedAt: DateTime(2026),
);

/// [f] is hit-testable and wholly inside the screen.
void expectWhole(WidgetTester tester, Finder f, String why) {
  expect(f.hitTestable(), findsWidgets, reason: why);
  final r = tester.getRect(f.first);
  final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
  expect(r.top, greaterThanOrEqualTo(-0.01), reason: why);
  expect(r.left, greaterThanOrEqualTo(-0.01), reason: why);
  expect(r.bottom, lessThanOrEqualTo(screen.height + 0.01), reason: why);
  expect(r.right, lessThanOrEqualTo(screen.width + 0.01), reason: why);
}

/// [inner] lies wholly inside [outer] (not clipped by it).
void expectInside(WidgetTester tester, Finder inner, Finder outer, String why) {
  final o = tester.getRect(outer);
  final i = tester.getRect(inner);
  expect(i.top, greaterThanOrEqualTo(o.top - 0.01), reason: why);
  expect(i.left, greaterThanOrEqualTo(o.left - 0.01), reason: why);
  expect(i.bottom, lessThanOrEqualTo(o.bottom + 0.01), reason: why);
  expect(i.right, lessThanOrEqualTo(o.right + 0.01), reason: why);
}

/// No text under [within] is cut short.
void expectNoCutText(WidgetTester tester, Finder within, String why) {
  for (final e
      in find
          .descendant(of: within, matching: find.byType(RichText))
          .evaluate()) {
    final p = e.renderObject! as RenderParagraph;
    expect(
      p.didExceedMaxLines,
      isFalse,
      reason: '$why: ${p.text.toPlainText()}',
    );
  }
}

void expectTilesWhole(WidgetTester tester, String why) {
  for (final (key, title) in [('game-29', '29'), ('game-poker', 'Poker')]) {
    final tile = find.byKey(ValueKey(key));
    expectWhole(tester, tile, '$key $why');
    final label = find.descendant(of: tile, matching: find.text(title));
    expect(label, findsOneWidget, reason: '$key title $why');
    expectInside(tester, label, tile, '$key title $why');
    // Big enough to be an easy target.
    final r = tester.getRect(tile);
    expect(r.height, greaterThanOrEqualTo(96), reason: '$key height $why');
    expect(r.width, greaterThanOrEqualTo(140), reason: '$key width $why');
    expectNoCutText(tester, tile, '$key $why');
  }
  final a = tester.getRect(find.byKey(const ValueKey('game-29')));
  final b = tester.getRect(find.byKey(const ValueKey('game-poker')));
  expect(a.overlaps(b), isFalse, reason: 'tiles overlap $why');
}

/// Where the glyphs of the text [f] are drawn, in global coordinates (a
/// centred text's widget can be much wider than its glyphs).
Rect glyphRect(WidgetTester tester, Finder f) {
  final p = tester.renderObject<RenderParagraph>(
    find.descendant(of: f, matching: find.byType(RichText)).first,
  );
  final boxes = p.getBoxesForSelection(
    TextSelection(baseOffset: 0, extentOffset: p.text.toPlainText().length),
  );
  final local = boxes
      .map((b) => b.toRect())
      .reduce((a, b) => a.expandToInclude(b));
  return local.shift(p.localToGlobal(Offset.zero));
}

void main() {
  setUpAll(() async {
    expect(await loadRealFonts(), isTrue, reason: 'SDK Roboto fonts');
  });

  for (final size in sizes) {
    testWidgets('picker tiles are whole at $size', (tester) async {
      await FriendsHarness().pump(tester, size: size);
      await tester.pumpAndSettle();
      expect(find.text('Card Games'), findsOneWidget);
      expectTilesWhole(tester, 'at $size');
      expect(tester.takeException(), isNull);
    });

    testWidgets('picker with Rejoin and Continue is whole at $size', (
      tester,
    ) async {
      await FriendsHarness(
        initialMatch: saved(southAuction()),
        activeRoom: _room,
      ).pump(tester, size: size);
      await tester.pumpAndSettle();
      expect(locationOf(tester), '/');
      expectTilesWhole(tester, 'at $size');
      final rejoin = find.byKey(const ValueKey('rejoin-room'));
      final cont = find.text('Continue 29');
      expectWhole(tester, rejoin, 'rejoin at $size');
      expectWhole(tester, cont, 'continue at $size');
      expect(find.text('Rejoin room 482 913'), findsOneWidget);
      for (final b in [rejoin, cont]) {
        for (final t in ['game-29', 'game-poker']) {
          expect(
            tester.getRect(b).overlaps(tester.getRect(find.byKey(ValueKey(t)))),
            isFalse,
            reason: '$b overlaps $t at $size',
          );
        }
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('poker hub and its bots dialog fit at $size', (tester) async {
      await FriendsHarness().pump(tester, size: size);
      await goTo(tester, '/poker');
      for (final key in [
        'poker-play-bots',
        'poker-play-friends',
        'poker-rules',
        'hub-back',
      ]) {
        expectWhole(tester, find.byKey(ValueKey(key)), '$key at $size');
      }
      await tester.tap(find.byKey(const ValueKey('poker-play-bots')));
      await tester.pumpAndSettle();
      // Offline poker is always 6 players: no seat picker.
      expect(find.byKey(const ValueKey('poker-seats-6')), findsNothing);
      expectWhole(
        tester,
        find.byKey(const ValueKey('poker-bots-players')),
        'players note at $size',
      );
      expectWhole(
        tester,
        find.byKey(const ValueKey('poker-difficulty-easy')),
        'easy at $size',
      );
      // The dialog scrolls on the shortest screens: Easy is in view first.
      await tester.ensureVisible(
        find.byKey(const ValueKey('poker-difficulty-hard')),
      );
      await tester.pumpAndSettle();
      expectWhole(
        tester,
        find.byKey(const ValueKey('poker-difficulty-hard')),
        'hard at $size',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('29 hub back button clears the title at $size', (tester) async {
      await FriendsHarness(
        initialMatch: saved(southAuction()),
        activeRoom: _room,
      ).pump(tester, size: size);
      await goTo(tester, '/29');
      final back = find.byKey(const ValueKey('hub-back'));
      expectWhole(tester, back, 'back at $size');
      for (final label in [
        '29',
        'Continue match',
        'New match vs bots',
        'Play with friends',
        'Rejoin room 482 913',
        'Rules',
      ]) {
        expectWhole(tester, find.text(label), '$label at $size');
        expect(
          glyphRect(tester, find.text(label)).overlaps(tester.getRect(back)),
          isFalse,
          reason: '$label under the back button at $size',
        );
      }
      expect(tester.takeException(), isNull);
    });
  }
}
