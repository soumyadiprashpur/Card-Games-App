import 'dart:convert';

import 'package:poker_engine/poker_engine.dart';
import 'package:test/test.dart';

const _bots = <PokerBot>[
  HardPokerBot(),
  EasyPokerBot(),
  TagPokerBot(),
  EasyPokerBot(),
  CallingStationPokerBot(),
  RandomPokerBot(),
];

PokerState _step(PokerState s) {
  final r = PokerEngine.apply(s, pokerBotAction(s, _bots[s.turn!]));
  return (r as PokerAccepted).state;
}

PokerState _viaJson(PokerState s) => PokerState.fromJson(
    (jsonDecode(jsonEncode(s.toJson())) as Map).cast<String, Object?>());

void main() {
  test('every state round-trips through JSON text unchanged', () {
    for (var seed = 1; seed <= 6; seed++) {
      var s = PokerEngine.newMatch(
          matchSeed: seed, config: PokerConfig(seats: 2 + seed % 5));
      for (var i = 0; i < 400 && s.phase != PokerPhase.matchEnd; i++) {
        final back = _viaJson(s);
        expect(back.toJson(), s.toJson());
        s = _step(s);
      }
    }
  });

  test('resuming from JSON mid-match gives an identical result', () {
    const config = PokerConfig(seats: 6);
    final straight = playOutPoker(
        PokerEngine.newMatch(matchSeed: 42, config: config), _bots);
    var s = PokerEngine.newMatch(matchSeed: 42, config: config);
    for (var i = 0; i < 150; i++) {
      s = _step(s);
    }
    final resumed = playOutPoker(_viaJson(s), _bots);
    expect(resumed.toJson(), straight.toJson());
    expect(resumed.winner, straight.winner);
  });

  test('the same seed always deals the same cards', () {
    const config = PokerConfig(seats: 4);
    final a = PokerEngine.newMatch(matchSeed: 9, config: config);
    final b = PokerEngine.newMatch(matchSeed: 9, config: config);
    expect(a.toJson(), b.toJson());
    final c = PokerEngine.newMatch(matchSeed: 10, config: config);
    expect(c.holeCards, isNot(a.holeCards));
  });

  test('moves and actions round-trip through JSON', () {
    for (final m in const <PokerMove>[
      FoldMove(),
      CheckMove(),
      CallMove(),
      BetMove(40),
      RaiseMove(120),
      AllInMove(),
    ]) {
      expect(PokerMove.fromJson(m.toJson()), m);
    }
    const a = PokerAction(
        seat: 3, move: RaiseMove(90), actionId: 'x1', expectedVersion: 7);
    final back = PokerAction.fromJson(a.toJson());
    expect([back.seat, back.move, back.actionId, back.expectedVersion],
        [3, const RaiseMove(90), 'x1', 7]);
  });

  group('seat views', () {
    test('never show other players\' hole cards before showdown', () {
      for (var seed = 0; seed < 40; seed++) {
        final seats = 2 + seed % 5;
        var s = PokerEngine.newMatch(
            matchSeed: seed, config: PokerConfig(seats: seats));
        for (var i = 0; i < 300 && s.phase != PokerPhase.matchEnd; i++) {
          for (var seat = 0; seat < seats; seat++) {
            final view = PokerEngine.viewFor(s, seat);
            expect(view.myHoleCards, s.holeCards[seat]);
            final j = view.toJson()
              ..remove('lastHandResult')
              ..remove('recentHandResults');
            final text = jsonEncode(j);
            for (var other = 0; other < seats; other++) {
              if (other == seat) continue;
              for (final c in s.holeCards[other]) {
                expect(text.contains('"${c.code}"'), isFalse,
                    reason: 'seat $seat sees ${c.code} of seat $other');
              }
            }
            expect(text.contains('matchSeed'), isFalse);
            expect(text.contains('"deck"'), isFalse);
          }
          final spectator = jsonEncode(PokerEngine.viewFor(s, -1).toJson()
            ..remove('lastHandResult')
            ..remove('recentHandResults'));
          for (final h in s.holeCards) {
            for (final c in h) {
              expect(spectator.contains('"${c.code}"'), isFalse);
            }
          }
          final prev = s;
          s = _step(s);
          // Hand results show only the hands that reached showdown.
          // (Later hands finished in the same step needed no decisions, so
          // their hole cards were dealt after `prev`.)
          final res =
              s.recentHandResults.isEmpty ? null : s.recentHandResults.first;
          if (res != null) {
            if (res.endedByFold) {
              expect(res.shown, isEmpty);
            } else {
              final shownSeats = res.shown.map((h) => h.seat).toSet();
              for (final h in res.shown) {
                expect(h.cards, prev.holeCards[h.seat]);
              }
              // Seats that had folded before the last action never show.
              for (var seat = 0; seat < seats; seat++) {
                if (prev.folded[seat]) {
                  expect(shownSeats.contains(seat), isFalse);
                }
              }
            }
          }
        }
      }
    });

    test('view round-trips through JSON', () {
      var s = PokerEngine.newMatch(
          matchSeed: 5, config: const PokerConfig(seats: 3));
      for (var i = 0; i < 200 && s.phase != PokerPhase.matchEnd; i++) {
        final v = PokerEngine.viewFor(s, s.turn!);
        final j = jsonDecode(jsonEncode(v.toJson())) as Map;
        final back = PokerSeatView.fromJson(j.cast<String, Object?>());
        expect(back.toJson(), v.toJson());
        expect(back.legal.moves, v.legal.moves);
        s = _step(s);
      }
    });

    test('the view carries legal actions only for the seat on turn', () {
      final s = PokerEngine.newMatch(
          matchSeed: 3, config: const PokerConfig(seats: 4));
      for (var seat = 0; seat < 4; seat++) {
        expect(PokerEngine.viewFor(s, seat).legal.isEmpty, seat != s.turn);
      }
    });
  });
}
