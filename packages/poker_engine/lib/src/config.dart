/// One blind level: small blind and big blind (no antes in v1).
class BlindLevel {
  const BlindLevel(this.small, this.big);

  final int small;
  final int big;

  Map<String, Object?> toJson() => {'small': small, 'big': big};
  factory BlindLevel.fromJson(Map<String, Object?> j) =>
      BlindLevel(j['small'] as int, j['big'] as int);

  @override
  bool operator ==(Object other) =>
      other is BlindLevel && other.small == small && other.big == big;
  @override
  int get hashCode => Object.hash(small, big);
  @override
  String toString() => '$small/$big';
}

/// Match settings for a sit-and-go.
class PokerConfig {
  const PokerConfig({
    this.seats = 6,
    this.startingStack = 1000,
    this.levels = defaultLevels,
    this.handsPerLevel = 10,
  });

  static const int minSeats = 2;
  static const int maxSeats = 10;

  /// 10/20 rising every [handsPerLevel] hands. After the last listed level,
  /// each further level doubles the previous one.
  static const List<BlindLevel> defaultLevels = [
    BlindLevel(10, 20),
    BlindLevel(15, 30),
    BlindLevel(25, 50),
    BlindLevel(50, 100),
    BlindLevel(75, 150),
    BlindLevel(100, 200),
    BlindLevel(150, 300),
    BlindLevel(200, 400),
    BlindLevel(300, 600),
    BlindLevel(400, 800),
    BlindLevel(500, 1000),
    BlindLevel(700, 1400),
    BlindLevel(1000, 2000),
  ];

  /// Number of seats at the table (2–10). Every seat starts with chips.
  final int seats;
  final int startingStack;
  final List<BlindLevel> levels;
  final int handsPerLevel;

  /// Total chips in play for the whole match.
  int get totalChips => seats * startingStack;

  /// Throws [ArgumentError] if the settings are unusable.
  void validate() {
    if (seats < minSeats || seats > maxSeats) {
      throw ArgumentError.value(seats, 'seats', 'must be 2..10');
    }
    if (startingStack <= 0) {
      throw ArgumentError.value(startingStack, 'startingStack', 'must be > 0');
    }
    if (handsPerLevel <= 0) {
      throw ArgumentError.value(handsPerLevel, 'handsPerLevel', 'must be > 0');
    }
    if (levels.isEmpty) throw ArgumentError.value(levels, 'levels', 'empty');
    for (final l in levels) {
      if (l.small <= 0 || l.big < l.small) {
        throw ArgumentError.value(l, 'levels', 'need 0 < small <= big');
      }
    }
  }

  /// 0-based blind level for hand [handNumber] (1-based).
  int levelIndexForHand(int handNumber) =>
      (handNumber < 1 ? 0 : handNumber - 1) ~/ handsPerLevel;

  /// The blinds for hand [handNumber] (1-based).
  BlindLevel levelForHand(int handNumber) =>
      level(levelIndexForHand(handNumber));

  /// The blinds of 0-based level [index]; doubles past the end of [levels].
  BlindLevel level(int index) {
    if (index < levels.length) return levels[index];
    final last = levels.last;
    final factor = 1 << (index - levels.length + 1).clamp(0, 40);
    return BlindLevel(last.small * factor, last.big * factor);
  }

  Map<String, Object?> toJson() => {
        'seats': seats,
        'startingStack': startingStack,
        'levels': [for (final l in levels) l.toJson()],
        'handsPerLevel': handsPerLevel,
      };

  factory PokerConfig.fromJson(Map<String, Object?> j) => PokerConfig(
        seats: j['seats'] as int,
        startingStack: j['startingStack'] as int,
        levels: List.unmodifiable([
          for (final l in j['levels'] as List)
            BlindLevel.fromJson((l as Map).cast<String, Object?>()),
        ]),
        handsPerLevel: j['handsPerLevel'] as int,
      );
}
