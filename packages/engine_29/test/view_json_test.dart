import 'dart:convert';

import 'package:engine_29/engine_29.dart';
import 'package:test/test.dart';

/// SeatView.fromJson must round-trip every view the engine can produce
/// (used by online clients and the server's test harness).
void main() {
  test('SeatView JSON round-trips for every seat through whole matches', () {
    for (var seed = 1; seed <= 6; seed++) {
      var s = Engine.newMatch(matchSeed: seed, firstDealer: seed % 4);
      const bots = [MediumBot(), MediumBot(), MediumBot(), MediumBot()];
      var checked = 0;
      while (s.phase != Phase.matchEnd) {
        for (var seat = 0; seat < 4; seat++) {
          final json = Engine.viewFor(s, seat).toJson();
          final wire = jsonDecode(jsonEncode(json)) as Map<String, Object?>;
          final back = SeatView.fromJson(wire);
          expect(back.toJson(), json);
          checked++;
        }
        final r = Engine.apply(s, botAction(s, bots[s.turn!]));
        s = (r as Accepted).state;
      }
      final last = Engine.viewFor(s, 0).toJson();
      expect(SeatView.fromJson(last).toJson(), last);
      expect(checked, greaterThan(100));
    }
  });

  test('SeatView.fromJson rejects malformed input', () {
    final good = Engine.viewFor(
            Engine.newMatch(matchSeed: 3, firstDealer: 0), 0)
        .toJson();
    expect(() => SeatView.fromJson({...good, 'phase': 'nope'}),
        throwsA(isA<ArgumentError>()));
    expect(() => SeatView.fromJson({...good, 'myHand': ['ZZ']}),
        throwsA(isA<FormatException>()));
    expect(() => SeatView.fromJson({...good, 'seat': 'x'}),
        throwsA(isA<TypeError>()));
  });
}
