/// Seats and teams (RULES.md §1).
///
/// Seats are `0=S, 1=E, 2=N, 3=W`, in anticlockwise order. The player on a
/// seat's right is [next]. Team 0 is NS (seats 0 and 2), team 1 is EW
/// (seats 1 and 3).
abstract final class Seats {
  static const int south = 0;
  static const int east = 1;
  static const int north = 2;
  static const int west = 3;

  static const List<String> names = ['S', 'E', 'N', 'W'];

  static int next(int seat) => (seat + 1) % 4;
  static int partner(int seat) => (seat + 2) % 4;
  static int team(int seat) => seat % 2;

  static int parse(String name) {
    final i = names.indexOf(name);
    if (i < 0) throw FormatException('Unknown seat: $name');
    return i;
  }
}

abstract final class Teams {
  static const int ns = 0;
  static const int ew = 1;
  static int other(int team) => 1 - team;
}
