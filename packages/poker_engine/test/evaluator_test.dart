import 'package:poker_engine/poker_engine.dart';
import 'package:test/test.dart';

HandRank ev(String codes) => evaluate7(pokerCards(codes));

/// Straightforward reference: score every 5-card subset.
int _ref5(List<PokerCard> h) {
  final ranks = h.map((c) => c.rank).toList()..sort((a, b) => b - a);
  final flush = h.every((c) => c.suit == h.first.suit);
  final distinct = ranks.toSet().toList()..sort((a, b) => b - a);
  int? straightHigh;
  if (distinct.length == 5) {
    if (distinct.first - distinct.last == 4) straightHigh = distinct.first;
    if (distinct.join(',') == '14,5,4,3,2') straightHigh = 5;
  }
  final counts = <int, int>{};
  for (final r in ranks) {
    counts[r] = (counts[r] ?? 0) + 1;
  }
  // Ranks ordered by (count desc, rank desc).
  final groups = counts.keys.toList()
    ..sort((a, b) => counts[b] != counts[a] ? counts[b]! - counts[a]! : b - a);
  final shape = groups.map((g) => counts[g]).join();
  int cat;
  List<int> key;
  if (straightHigh != null && flush) {
    cat = 8;
    key = [straightHigh];
  } else if (shape == '41') {
    cat = 7;
    key = groups;
  } else if (shape == '32') {
    cat = 6;
    key = groups;
  } else if (flush) {
    cat = 5;
    key = ranks;
  } else if (straightHigh != null) {
    cat = 4;
    key = [straightHigh];
  } else if (shape == '311') {
    cat = 3;
    key = groups;
  } else if (shape == '221') {
    cat = 2;
    key = groups;
  } else if (shape == '2111') {
    cat = 1;
    key = groups;
  } else {
    cat = 0;
    key = ranks;
  }
  var v = cat << 20;
  for (var i = 0; i < key.length; i++) {
    v |= (key[i] - 2) << (16 - 4 * i);
  }
  return v;
}

int _refBest(List<PokerCard> cards) {
  var best = -1;
  final n = cards.length;
  for (var mask = 0; mask < (1 << n); mask++) {
    var bits = 0;
    for (var i = 0; i < n; i++) {
      if (mask & (1 << i) != 0) bits++;
    }
    if (bits != 5) continue;
    final five = [
      for (var i = 0; i < n; i++)
        if (mask & (1 << i) != 0) cards[i],
    ];
    final v = _ref5(five);
    if (v > best) best = v;
  }
  return best;
}

void main() {
  group('categories', () {
    final cases = {
      'AS KS QS JS TS 2D 3C': (HandCategory.straightFlush, 'Royal flush'),
      '9H 8H 7H 6H 5H AC AD': (
        HandCategory.straightFlush,
        'Straight flush, 9 high'
      ),
      'AD 2D 3D 4D 5D KS KC': (
        HandCategory.straightFlush,
        'Straight flush, 5 high'
      ),
      'QS QH QD QC 2S 3H 4D': (
        HandCategory.fourOfAKind,
        'Four of a kind, Queens'
      ),
      'KS KH KD 3C 3S 9H 2D': (
        HandCategory.fullHouse,
        'Full house, Kings full of 3s'
      ),
      'AH JH 9H 4H 2H KS KD': (HandCategory.flush, 'Flush, Ace high'),
      '9S 8H 7D 6C 5S 2H 2D': (HandCategory.straight, 'Straight, 9 high'),
      'AS 2H 3D 4C 5S KH QD': (HandCategory.straight, 'Straight, 5 high'),
      'TS JH QD KC AS 2H 2D': (HandCategory.straight, 'Straight, Ace high'),
      '7S 7H 7D KC 2S 3H 9D': (
        HandCategory.threeOfAKind,
        'Three of a kind, 7s'
      ),
      'KS KH 9D 9C 2S 3H 4D': (HandCategory.twoPair, 'Two pair, Kings and 9s'),
      'AS AH 5D 8C TS 3H 2D': (HandCategory.pair, 'Pair of Aces'),
      'AS QH 9D 7C 5S 3H 2D': (HandCategory.highCard, 'High card, Ace'),
    };
    cases.forEach((codes, expected) {
      test(codes, () {
        final r = ev(codes);
        expect(r.category, expected.$1);
        expect(r.describe(), expected.$2);
      });
    });
  });

  test('category order', () {
    final ordered = [
      'AS QH 9D 7C 5S 3H 2D',
      '2S 2H 5D 8C TS 3H 4D'.replaceAll('4D', 'KD'),
      'KS KH 9D 9C 2S 3H 4D',
      '7S 7H 7D KC 2S 3H 9D',
      '9S 8H 7D 6C 5S 2H 2D',
      'AH JH 9H 4H 2H KS KD',
      'KS KH KD 3C 3S 9H 2D',
      'QS QH QD QC 2S 3H 4D',
      '9H 8H 7H 6H 5H AC AD',
    ].map(ev).toList();
    for (var i = 1; i < ordered.length; i++) {
      expect(ordered[i] > ordered[i - 1], isTrue, reason: '$i');
    }
  });

  group('kickers and ties', () {
    test('pair kicker decides', () {
      expect(ev('AS AH KD 8C 5S 3H 2D') > ev('AC AD QD 8C 5S 3H 2D'), isTrue);
    });
    test('two pair: kicker counts, third pair does not', () {
      // Board KK99 4 with a 3 and a 2: best kicker is the 4.
      final a = ev('KS KH 9D 9C 4S 3H 3D');
      final b = ev('KS KH 9D 9C 4S 2H 2D');
      expect(a, b); // both play K K 9 9 4
      expect(ev('KS KH 9D 9C 4S AH 2D') > a, isTrue);
    });
    test('wheel loses to six-high straight', () {
      expect(ev('6S 2H 3D 4C 5S KH QD') > ev('AS 2H 3D 4C 5S KH QD'), isTrue);
    });
    test('flush compares all five cards', () {
      expect(ev('AH JH 9H 4H 3H KS KD') > ev('AH JH 9H 4H 2H KS KD'), isTrue);
    });
    test('board plays: split', () {
      final board = 'AS KS QH JD TC';
      expect(ev('$board 2H 3H'), ev('$board 4D 5C'));
    });
    test('full house: higher trips first, two trips use best pair', () {
      expect(ev('3S 3H 3D 2C 2S AH KD') < ev('4S 4H 4D 2C 2S 7H 8D'), isTrue);
      expect(
          ev('9S 9H 9D 5C 5S 5H KD').describe(), 'Full house, 9s full of 5s');
    });
    test('quads kicker', () {
      expect(ev('QS QH QD QC AS 3H 4D') > ev('QS QH QD QC KS 3H 4D'), isTrue);
    });
    test('5 and 6 cards work', () {
      expect(ev('AS KS QS JS TS').describe(), 'Royal flush');
      expect(ev('2S 2H 5D 8C TS 3H').category, HandCategory.pair);
    });
  });

  test('matches a brute-force reference on 30k random hands', () {
    final rng = PokerRng(99);
    for (var t = 0; t < 30000; t++) {
      final deck = List.of(PokerCard.fullDeck);
      final n = 5 + t % 3;
      final hand = <PokerCard>[];
      for (var i = 0; i < n; i++) {
        hand.add(deck.removeAt(rng.nextInt(deck.length)));
      }
      final ref = n == 5 ? _ref5(hand) : _refBest(hand);
      expect(evaluate7(hand).value, ref, reason: hand.join(' '));
    }
  });

  test('card parsing', () {
    expect(PokerCard.parse('10d').code, 'TD');
    expect(PokerCard.parse('AS').display, 'A♠');
    for (final c in PokerCard.fullDeck) {
      expect(PokerCard.fromId(c.id), c);
      expect(PokerCard.parse(c.code), c);
    }
    expect(() => PokerCard.parse('1S'), throwsFormatException);
  });
}
