import 'package:engine_29/src/card.dart';
import 'package:engine_29/src/rng.dart';
import 'package:engine_29/src/seat.dart';
import 'package:test/test.dart';

void main() {
  group('cards', () {
    test('deck has 32 unique cards worth 28 points', () {
      expect(Card.fullDeck.length, 32);
      expect(Card.fullDeck.toSet().length, 32);
      expect(Card.fullDeck.fold<int>(0, (s, c) => s + c.points), 28);
    });

    test('rank order is J 9 A 10 K Q 8 7', () {
      final order = [...Rank.values]
        ..sort((a, b) => b.strength.compareTo(a.strength));
      expect(order.map((r) => r.code).join(' '), 'J 9 A 10 K Q 8 7');
    });

    test('points: J=3, 9=2, A=1, 10=1, others 0', () {
      expect(Card.parse('JS').points, 3);
      expect(Card.parse('9H').points, 2);
      expect(Card.parse('AD').points, 1);
      expect(Card.parse('10C').points, 1);
      for (final c in ['KS', 'QS', '8S', '7S']) {
        expect(Card.parse(c).points, 0);
      }
    });

    test('parse and code round-trip', () {
      for (final c in Card.fullDeck) {
        expect(Card.parse(c.code), c);
      }
      expect(() => Card.parse('1S'), throwsFormatException);
      expect(() => Card.parse('JX'), throwsFormatException);
    });
  });

  group('seats', () {
    test('anticlockwise order S -> E -> N -> W', () {
      expect(Seats.next(Seats.south), Seats.east);
      expect(Seats.next(Seats.east), Seats.north);
      expect(Seats.next(Seats.north), Seats.west);
      expect(Seats.next(Seats.west), Seats.south);
    });

    test('teams and partners', () {
      expect(Seats.team(Seats.south), Teams.ns);
      expect(Seats.team(Seats.north), Teams.ns);
      expect(Seats.team(Seats.east), Teams.ew);
      expect(Seats.team(Seats.west), Teams.ew);
      expect(Seats.partner(Seats.north), Seats.south);
    });
  });

  group('rng and shuffle', () {
    test('same seed gives the same deck; different hands differ', () {
      expect(shuffledDeck(42, 1), shuffledDeck(42, 1));
      expect(shuffledDeck(42, 1), isNot(shuffledDeck(42, 2)));
      expect(shuffledDeck(42, 1), isNot(shuffledDeck(43, 1)));
    });

    test('shuffled deck is a permutation of the full deck', () {
      for (var h = 1; h <= 50; h++) {
        final d = shuffledDeck(7, h);
        expect(d.toSet(), Card.fullDeck.toSet());
      }
    });

    test('rng is pinned (detects accidental algorithm changes)', () {
      final r = Rng(1);
      final first = [r.nextUint32(), r.nextUint32(), r.nextUint32()];
      // Reference values from the standard JavaScript mulberry32 (seed 1).
      expect(first, [2693262067, 11749833, 2265367787]);
    });

    test('nextInt stays in range and covers all values', () {
      final r = Rng(99);
      final seen = <int>{};
      for (var i = 0; i < 1000; i++) {
        final v = r.nextInt(7);
        expect(v, inInclusiveRange(0, 6));
        seen.add(v);
      }
      expect(seen.length, 7);
    });
  });
}
