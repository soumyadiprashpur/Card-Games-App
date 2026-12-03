/// Cards, suits, ranks and points for 29 (RULES.md §1–§2).
library;

enum Suit {
  spades('S', '♠'),
  hearts('H', '♥'),
  diamonds('D', '♦'),
  clubs('C', '♣');

  const Suit(this.code, this.symbol);

  final String code;
  final String symbol;

  static Suit fromCode(String code) => values.firstWhere(
        (s) => s.code == code,
        orElse: () => throw FormatException('Unknown suit code: $code'),
      );
}

/// Ranks in 29 order. [strength] is higher for stronger cards:
/// J > 9 > A > 10 > K > Q > 8 > 7.
enum Rank {
  jack('J', 3, 8),
  nine('9', 2, 7),
  ace('A', 1, 6),
  ten('10', 1, 5),
  king('K', 0, 4),
  queen('Q', 0, 3),
  eight('8', 0, 2),
  seven('7', 0, 1);

  const Rank(this.code, this.points, this.strength);

  final String code;
  final int points;
  final int strength;

  static Rank fromCode(String code) => values.firstWhere(
        (r) => r.code == code,
        orElse: () => throw FormatException('Unknown rank code: $code'),
      );
}

class Card {
  const Card(this.rank, this.suit);

  /// Parses codes like `JS`, `10H`, `7C`.
  factory Card.parse(String code) {
    if (code.length < 2) throw FormatException('Bad card code: $code');
    return Card(
      Rank.fromCode(code.substring(0, code.length - 1)),
      Suit.fromCode(code.substring(code.length - 1)),
    );
  }

  final Rank rank;
  final Suit suit;

  int get points => rank.points;
  String get code => '${rank.code}${suit.code}';
  String get display => '${rank.code}${suit.symbol}';

  /// All 32 cards in a fixed canonical order (suit by suit, rank high → low).
  static final List<Card> fullDeck = List.unmodifiable([
    for (final s in Suit.values)
      for (final r in Rank.values) Card(r, s),
  ]);

  @override
  bool operator ==(Object other) =>
      other is Card && other.rank == rank && other.suit == suit;

  @override
  int get hashCode => suit.index * 8 + rank.index;

  @override
  String toString() => code;
}

/// Parses a space-separated list of card codes, e.g. `"JS 9S 7H"`.
List<Card> cards(String codes) => codes.trim().isEmpty
    ? <Card>[]
    : codes.trim().split(RegExp(r'\s+')).map(Card.parse).toList();
