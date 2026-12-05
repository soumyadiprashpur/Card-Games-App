import 'card.dart';

/// Small deterministic 32-bit PRNG (mulberry32), written with 32-bit-safe
/// arithmetic so it gives identical results on the Dart VM and on the web.
///
/// `dart:math` `Random(seed)` is not guaranteed to stay the same across SDK
/// versions or platforms, so the engine uses this instead. (Same algorithm
/// as engine_29's `Rng`; copied so this package stays independent.)
class PokerRng {
  PokerRng(int seed) : _state = seed & _mask;

  /// Derives a generator from several integers (e.g. match seed + hand number).
  factory PokerRng.derive(List<int> parts) {
    var h = 0x9E3779B9;
    for (final p in parts) {
      final lo = p & _mask;
      final hi = (p ~/ 0x100000000) & _mask;
      h = _fmix(h ^ lo);
      h = _fmix((h + 0x7F4A7C15) & _mask ^ hi);
    }
    return PokerRng(h);
  }

  static const int _mask = 0xFFFFFFFF;
  int _state;

  int nextUint32() {
    _state = (_state + 0x6D2B79F5) & _mask;
    var t = _state;
    t = _imul(t ^ (t >>> 15), t | 1);
    t = (t ^ ((t + _imul(t ^ (t >>> 7), t | 61)) & _mask)) & _mask;
    return (t ^ (t >>> 14)) & _mask;
  }

  /// Uniform integer in `[0, n)`, without modulo bias.
  int nextInt(int n) {
    if (n <= 0) throw ArgumentError.value(n, 'n', 'must be positive');
    const range = 0x100000000;
    final limit = range - (range % n);
    while (true) {
      final r = nextUint32();
      if (r < limit) return r % n;
    }
  }

  /// Uniform double in `[0, 1)`.
  double nextDouble() => nextUint32() / 0x100000000;

  static int _imul(int a, int b) {
    final ah = (a >>> 16) & 0xFFFF, al = a & 0xFFFF;
    final bh = (b >>> 16) & 0xFFFF, bl = b & 0xFFFF;
    return (al * bl + (((ah * bl + al * bh) & 0xFFFF) << 16)) & _mask;
  }

  static int _fmix(int h) {
    h &= _mask;
    h ^= h >>> 16;
    h = _imul(h, 0x85EBCA6B);
    h ^= h >>> 13;
    h = _imul(h, 0xC2B2AE35);
    h ^= h >>> 16;
    return h & _mask;
  }
}

/// The shuffled 52-card deck for hand [handNumber] of a match.
List<PokerCard> pokerShuffledDeck(int matchSeed, int handNumber) {
  final deck = List<PokerCard>.of(PokerCard.fullDeck);
  final rng = PokerRng.derive([matchSeed, handNumber, 0xDEC]);
  for (var i = deck.length - 1; i > 0; i--) {
    final j = rng.nextInt(i + 1);
    final tmp = deck[i];
    deck[i] = deck[j];
    deck[j] = tmp;
  }
  return deck;
}

/// The random source for a bot decision. It is derived from values the host
/// (app or server) knows, never from the bot's view, so the match seed is
/// never exposed to players.
PokerRng pokerBotRng(int matchSeed, int stateVersion, int seat) =>
    PokerRng.derive([matchSeed, stateVersion, seat, 0xB07]);
