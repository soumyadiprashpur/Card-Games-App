/// Fast best-5-of-N hand evaluator (N = 5, 6 or 7).
///
/// Cards are handled as dense ids (0–51, see [PokerCard.id]); a hand's value
/// is a single int, so comparing two hands is comparing two ints. The bots'
/// Monte Carlo equity uses [handValueOfIds] directly.
library;

import 'dart:typed_data';

import 'card.dart';

enum HandCategory {
  highCard('High card'),
  pair('Pair'),
  twoPair('Two pair'),
  threeOfAKind('Three of a kind'),
  straight('Straight'),
  flush('Flush'),
  fullHouse('Full house'),
  fourOfAKind('Four of a kind'),
  straightFlush('Straight flush');

  const HandCategory(this.label);

  /// Plain-English name, e.g. "Full house".
  final String label;
}

/// The value of a poker hand. Higher is better; equal values tie.
///
/// Encoding: `category << 20 | r1 << 16 | r2 << 12 | r3 << 8 | r4 << 4 | r5`,
/// where r1..r5 are the deciding ranks (0 = deuce … 12 = ace) in order of
/// importance (e.g. for two pair: high pair, low pair, kicker, 0, 0).
class HandRank implements Comparable<HandRank> {
  const HandRank(this.value);

  final int value;

  HandCategory get category => HandCategory.values[value >> 20];

  /// The deciding ranks as card ranks (2–14), most important first.
  /// Unused slots are left out.
  List<int> get ranks {
    final n = switch (category) {
      HandCategory.highCard || HandCategory.flush => 5,
      HandCategory.pair => 4,
      HandCategory.twoPair || HandCategory.threeOfAKind => 3,
      HandCategory.fullHouse || HandCategory.fourOfAKind => 2,
      HandCategory.straight || HandCategory.straightFlush => 1,
    };
    return [for (var i = 0; i < n; i++) ((value >> (16 - 4 * i)) & 0xF) + 2];
  }

  @override
  int compareTo(HandRank other) => value.compareTo(other.value);
  bool operator >(HandRank other) => value > other.value;
  bool operator <(HandRank other) => value < other.value;
  bool operator >=(HandRank other) => value >= other.value;
  bool operator <=(HandRank other) => value <= other.value;

  @override
  bool operator ==(Object other) => other is HandRank && other.value == value;
  @override
  int get hashCode => value.hashCode;

  /// Plain English, e.g. "Two pair, Kings and 9s", "Flush, Ace high",
  /// "Full house, Kings full of 3s", "Royal flush".
  String describe() {
    final r = ranks;
    switch (category) {
      case HandCategory.highCard:
        return 'High card, ${_name(r[0])}';
      case HandCategory.pair:
        return 'Pair of ${_plural(r[0])}';
      case HandCategory.twoPair:
        return 'Two pair, ${_plural(r[0])} and ${_plural(r[1])}';
      case HandCategory.threeOfAKind:
        return 'Three of a kind, ${_plural(r[0])}';
      case HandCategory.straight:
        return 'Straight, ${_name(r[0])} high';
      case HandCategory.flush:
        return 'Flush, ${_name(r[0])} high';
      case HandCategory.fullHouse:
        return 'Full house, ${_plural(r[0])} full of ${_plural(r[1])}';
      case HandCategory.fourOfAKind:
        return 'Four of a kind, ${_plural(r[0])}';
      case HandCategory.straightFlush:
        return r[0] == 14
            ? 'Royal flush'
            : 'Straight flush, ${_name(r[0])} high';
    }
  }

  static String _name(int rank) => switch (rank) {
        14 => 'Ace',
        13 => 'King',
        12 => 'Queen',
        11 => 'Jack',
        _ => '$rank',
      };

  static String _plural(int rank) =>
      rank >= 11 ? '${_name(rank)}s' : '${rank}s';

  @override
  String toString() => describe();
}

/// Evaluates the best 5-card hand from 5–7 cards.
HandRank evaluate7(List<PokerCard> cards) {
  if (cards.length < 5 || cards.length > 7) {
    throw ArgumentError.value(cards.length, 'cards', 'need 5 to 7 cards');
  }
  final ids = Int32List(cards.length);
  for (var i = 0; i < cards.length; i++) {
    ids[i] = cards[i].id;
  }
  return HandRank(handValueOfIds(ids, cards.length));
}

// ---------------------------------------------------------------------------
// Fast core

final Int8List _straightHigh = _buildStraightTable();
final Int8List _highBit = _buildHighBitTable();
final Uint8List _bitCount = _buildBitCountTable();

Int8List _buildStraightTable() {
  final t = Int8List(8192);
  for (var m = 0; m < 8192; m++) {
    var best = -1;
    for (var high = 12; high >= 4; high--) {
      final need = 0x1F << (high - 4);
      if (m & need == need) {
        best = high;
        break;
      }
    }
    // Wheel: A-2-3-4-5 (ace bit 12 plus bits 0..3), five high (rank 3).
    if (best < 0 && (m & 0x100F) == 0x100F) best = 3;
    t[m] = best;
  }
  return t;
}

Int8List _buildHighBitTable() {
  final t = Int8List(8192);
  t[0] = -1;
  for (var m = 1; m < 8192; m++) {
    var b = 12;
    while (m & (1 << b) == 0) {
      b--;
    }
    t[m] = b;
  }
  return t;
}

Uint8List _buildBitCountTable() {
  final t = Uint8List(8192);
  for (var m = 1; m < 8192; m++) {
    t[m] = t[m >> 1] + (m & 1);
  }
  return t;
}

/// High rank (0..12) of the best straight in a 13-bit rank mask, or -1.
/// (Internal; used by the bots' draw detection.)
int straightHighOfMask(int rankMask) => _straightHigh[rankMask & 0x1FFF];

/// Number of set bits in a 13-bit mask. (Internal.)
int bitCount13(int mask) => _bitCount[mask & 0x1FFF];

/// The top [n] ranks of [mask] packed into the kicker slots starting at
/// slot 0 (bits 16..19), i.e. `r1 << 16 | r2 << 12 | ...`.
int _topRanks(int mask, int n, int startShift) {
  var v = 0;
  var shift = startShift;
  for (var i = 0; i < n && mask != 0; i++) {
    final b = _highBit[mask];
    v |= b << shift;
    mask &= ~(1 << b);
    shift -= 4;
  }
  return v;
}

/// Value of the best 5-card hand among the first [n] (5..7) card ids in
/// [ids]. See [HandRank] for the encoding.
int handValueOfIds(List<int> ids, int n) {
  var s0 = 0, s1 = 0, s2 = 0, s3 = 0;
  var m1 = 0, m2 = 0, m3 = 0, m4 = 0;
  for (var i = 0; i < n; i++) {
    final id = ids[i];
    final b = 1 << (id >> 2);
    switch (id & 3) {
      case 0:
        s0 |= b;
      case 1:
        s1 |= b;
      case 2:
        s2 |= b;
      default:
        s3 |= b;
    }
    m4 |= m3 & b;
    m3 |= m2 & b;
    m2 |= m1 & b;
    m1 |= b;
  }
  return _valueFromMasks(s0, s1, s2, s3, m1, m2, m3, m4);
}

/// Value of hole cards [h1], [h2] plus the first [boardCount] ids of [board].
int handValueOf2Plus(int h1, int h2, List<int> board, int boardCount) {
  var s0 = 0, s1 = 0, s2 = 0, s3 = 0;
  var m1 = 0, m2 = 0, m3 = 0, m4 = 0;
  for (var i = -2; i < boardCount; i++) {
    final id = i == -2 ? h1 : (i == -1 ? h2 : board[i]);
    final b = 1 << (id >> 2);
    switch (id & 3) {
      case 0:
        s0 |= b;
      case 1:
        s1 |= b;
      case 2:
        s2 |= b;
      default:
        s3 |= b;
    }
    m4 |= m3 & b;
    m3 |= m2 & b;
    m2 |= m1 & b;
    m1 |= b;
  }
  return _valueFromMasks(s0, s1, s2, s3, m1, m2, m3, m4);
}

int _valueFromMasks(
    int s0, int s1, int s2, int s3, int m1, int m2, int m3, int m4) {
  // Flush (at most one suit can have 5+ of 7 cards).
  var flushMask = 0;
  if (_bitCount[s0] >= 5) {
    flushMask = s0;
  } else if (_bitCount[s1] >= 5) {
    flushMask = s1;
  } else if (_bitCount[s2] >= 5) {
    flushMask = s2;
  } else if (_bitCount[s3] >= 5) {
    flushMask = s3;
  }
  if (flushMask != 0) {
    final sf = _straightHigh[flushMask];
    if (sf >= 0) return (8 << 20) | (sf << 16);
  }
  if (m4 != 0) {
    final q = _highBit[m4];
    return (7 << 20) | (q << 16) | (_highBit[m1 & ~(1 << q)] << 12);
  }
  if (m3 != 0) {
    final t = _highBit[m3];
    final rest = m2 & ~(1 << t);
    if (rest != 0) {
      return (6 << 20) | (t << 16) | (_highBit[rest] << 12);
    }
  }
  if (flushMask != 0) return (5 << 20) | _topRanks(flushMask, 5, 16);
  final st = _straightHigh[m1];
  if (st >= 0) return (4 << 20) | (st << 16);
  if (m3 != 0) {
    final t = _highBit[m3];
    return (3 << 20) | (t << 16) | _topRanks(m1 & ~(1 << t), 2, 12);
  }
  if (m2 != 0) {
    final p1 = _highBit[m2];
    final rest = m2 & ~(1 << p1);
    if (rest != 0) {
      final p2 = _highBit[rest];
      return (2 << 20) |
          (p1 << 16) |
          (p2 << 12) |
          (_highBit[m1 & ~(1 << p1) & ~(1 << p2)] << 8);
    }
    return (1 << 20) | (p1 << 16) | _topRanks(m1 & ~(1 << p1), 3, 12);
  }
  return _topRanks(m1, 5, 16);
}
