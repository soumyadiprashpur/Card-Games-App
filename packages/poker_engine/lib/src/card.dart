/// Cards for Texas Hold'em: a standard 52-card deck.
library;

/// Suits, in the same order as engine_29's `Suit` (so UI code can map them).
enum PokerSuit {
  spades('S', '♠'),
  hearts('H', '♥'),
  diamonds('D', '♦'),
  clubs('C', '♣');

  const PokerSuit(this.code, this.symbol);

  final String code;
  final String symbol;

  bool get isRed => this == hearts || this == diamonds;

  static PokerSuit fromCode(String code) => values.firstWhere(
        (s) => s.code == code.toUpperCase(),
        orElse: () => throw FormatException('Unknown suit code: $code'),
      );
}

/// A playing card. [rank] is 2–14 (11 = Jack, 12 = Queen, 13 = King,
/// 14 = Ace).
class PokerCard {
  const PokerCard(this.rank, this.suit)
      : assert(rank >= 2 && rank <= 14, 'rank must be 2..14');

  /// The card with dense index [id] (0–51), see [id].
  factory PokerCard.fromId(int id) => _all[id];

  /// Parses codes like `AS`, `TD`, `10D`, `9h`, `2C`.
  factory PokerCard.parse(String code) {
    final c = code.trim().toUpperCase();
    if (c.length < 2 || c.length > 3) {
      throw FormatException('Bad card code: $code');
    }
    final r = c.substring(0, c.length - 1);
    final rank = switch (r) {
      'A' => 14,
      'K' => 13,
      'Q' => 12,
      'J' => 11,
      'T' || '10' => 10,
      _ => int.tryParse(r) ?? -1,
    };
    if (rank < 2 || rank > 14) throw FormatException('Bad card code: $code');
    return PokerCard(rank, PokerSuit.fromCode(c.substring(c.length - 1)));
  }

  final int rank;
  final PokerSuit suit;

  /// Dense index 0–51: `(rank - 2) * 4 + suit.index`. Used by the evaluator.
  int get id => (rank - 2) * 4 + suit.index;

  /// Rank as one character: `A K Q J T 9 … 2`.
  String get rankCode => rankCodeOf(rank);

  /// Rank as shown on a card face: `A K Q J 10 9 … 2`.
  String get rankLabel => rank == 10 ? '10' : rankCode;

  /// Compact code, e.g. `AS`, `TD`, `2C`. This is the JSON form.
  String get code => '$rankCode${suit.code}';

  /// For logs and text UI, e.g. `A♠`, `10♦`.
  String get display => '$rankLabel${suit.symbol}';

  static String rankCodeOf(int rank) => switch (rank) {
        14 => 'A',
        13 => 'K',
        12 => 'Q',
        11 => 'J',
        10 => 'T',
        _ => '$rank',
      };

  static final List<PokerCard> _all = List.unmodifiable([
    for (var id = 0; id < 52; id++)
      PokerCard(id ~/ 4 + 2, PokerSuit.values[id % 4]),
  ]);

  /// All 52 cards in canonical order (by [id]).
  static List<PokerCard> get fullDeck => _all;

  @override
  bool operator ==(Object other) =>
      other is PokerCard && other.rank == rank && other.suit == suit;

  @override
  int get hashCode => id;

  @override
  String toString() => code;
}

/// Parses a space-separated list of card codes, e.g. `"AS KD 7H"`.
List<PokerCard> pokerCards(String codes) => codes.trim().isEmpty
    ? <PokerCard>[]
    : codes.trim().split(RegExp(r'\s+')).map(PokerCard.parse).toList();
