import 'package:poker_engine/poker_engine.dart';

/// 1234567 -> "1,234,567".
String chips(int n) {
  final neg = n < 0;
  final s = n.abs().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return neg ? '-$b' : b.toString();
}

/// 1 -> "1st", 2 -> "2nd", 11 -> "11th".
String ordinal(int n) {
  final teen = n % 100 >= 11 && n % 100 <= 13;
  final suffix = teen
      ? 'th'
      : switch (n % 10) {
          1 => 'st',
          2 => 'nd',
          3 => 'rd',
          _ => 'th',
        };
  return '$n$suffix';
}

/// "Hand 12 · Blinds 25/50".
String handAndBlinds(PokerSeatView v) =>
    'Hand ${v.handNumber} · Blinds ${chips(v.smallBlind)}/${chips(v.bigBlind)}';

/// "next level in 3 hands" (or "next level after this hand").
String nextLevelText(PokerSeatView v) {
  if (v.phase == PokerPhase.matchEnd) return 'match over';
  final n = v.handsLeftAtLevel;
  return n <= 1 ? 'next level after this hand' : 'next level in $n hands';
}

/// "A", "A and B", "A, B and C".
String joinNames(List<String> names) {
  if (names.length <= 1) return names.join();
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

/// "a Flush, Ace high", "Two pair, Kings and 9s", "a Pair of Kings".
String withArticle(String description) {
  const takesA = ['Flush', 'Pair', 'Straight', 'Full house', 'Royal'];
  return takesA.any(description.startsWith) ? 'a $description' : description;
}

bool _isYou(String name) => name == 'You';

/// The lines of a hand result, e.g. "You win 340 with a Flush, Ace high",
/// one per pot, then who went out. [nameOf] gives seat names, [placeOf] the
/// finishing place of a busted seat.
List<String> handResultLines(
  PokerHandResult r,
  String Function(int seat) nameOf,
  int? Function(int seat) placeOf,
) {
  final lines = <String>[];
  final multi = r.pots.length > 1;
  for (var i = 0; i < r.pots.length; i++) {
    final p = r.pots[i];
    if (p.winners.isEmpty) continue;
    final label = !multi
        ? ''
        : i == 0
        ? 'Main pot: '
        : r.pots.length == 2
        ? 'Side pot: '
        : 'Side pot $i: ';
    final names = [for (final w in p.winners) nameOf(w)];
    final desc = p.handDescription;
    final how = desc == null ? '' : ' with ${withArticle(desc)}';
    if (names.length == 1) {
      final verb = _isYou(names.first) ? 'win' : 'wins';
      lines.add('$label${names.first} $verb ${chips(p.amount)}$how');
    } else {
      final even = p.shares.toSet().length == 1;
      final each = even
          ? '${chips(p.shares.first)} each'
          : p.shares.map(chips).join(' / ');
      lines.add(
        '$label${joinNames(names)} split ${chips(p.amount)} ($each)$how',
      );
    }
  }
  if (r.endedByFold) lines.add('Everyone else folded.');
  for (final s in r.bustedSeats) {
    final name = nameOf(s);
    final place = placeOf(s);
    final where = place == null ? '' : ' in ${ordinal(place)} place';
    lines.add(_isYou(name) ? 'You are out$where.' : '$name is out$where.');
  }
  return lines;
}

/// The headline of a result: the first winner line, used for semantics.
String handResultHeadline(
  PokerHandResult r,
  String Function(int seat) nameOf,
) => handResultLines(r, nameOf, (_) => null).firstOrNull ?? 'Hand over';
