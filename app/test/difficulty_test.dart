import 'dart:convert';

import 'package:engine_29/engine_29.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:twentynine/src/persistence/saved_match.dart';

void main() {
  test('only Easy and Hard exist', () {
    expect(Difficulty.values, [Difficulty.easy, Difficulty.hard]);
    expect(Difficulty.easy.label, 'Easy');
    expect(Difficulty.hard.label, 'Hard');
    expect(Difficulty.easy.description, 'Strong partner, weaker opponents');
    expect(Difficulty.hard.description, 'Everyone plays their best');
  });

  test('Hard: all three bots are HardBot', () {
    for (final seat in [Seats.east, Seats.north, Seats.west]) {
      expect(Difficulty.hard.botFor(seat, Seats.south), isA<HardBot>());
    }
  });

  test('Easy: partner is HardBot, opponents are MediumBot', () {
    final d = Difficulty.easy;
    expect(d.botFor(Seats.north, Seats.south), isA<HardBot>());
    for (final seat in [Seats.east, Seats.west]) {
      final bot = d.botFor(seat, Seats.south);
      expect(bot, isA<MediumBot>());
      expect(bot, isNot(isA<HardBot>()));
    }
    // Relative to wherever the human sits.
    expect(d.botFor(Seats.west, Seats.east), isA<HardBot>());
    expect(d.botFor(Seats.north, Seats.east), isNot(isA<HardBot>()));
  });

  test('a save with "medium" loads as Hard; easy/hard round-trip', () {
    final m = SavedMatch(
      state: Engine.newMatch(matchSeed: 7, firstDealer: Seats.west),
      log: const [],
      acknowledgedHand: 0,
      difficulty: Difficulty.easy,
      humanSeat: Seats.south,
      statsRecorded: false,
    );
    Map<String, Object?> roundTrip(Map<String, Object?> j) =>
        (jsonDecode(jsonEncode(j)) as Map).cast<String, Object?>();

    final old = roundTrip(m.toJson())..['difficulty'] = 'medium';
    expect(SavedMatch.fromJson(old).difficulty, Difficulty.hard);
    for (final d in Difficulty.values) {
      final j = roundTrip(m.toJson())..['difficulty'] = d.name;
      expect(SavedMatch.fromJson(j).difficulty, d);
    }
    expect(Difficulty.fromName('medium'), Difficulty.hard);
  });
}
