import 'package:material_ui/material_ui.dart' hide Card;

/// A seat's connection, for the small dot on its plate (online only).
enum PokerSeatLink {
  /// The player is connected and playing their own seat.
  on,

  /// Disconnected, away, or a bot is playing for them.
  off,

  /// My own connection is down, so nobody's state is known.
  unknown,
}

/// Optional online extras for the poker table: a banner above the felt, a
/// connection dot per seat, the acting seat's turn countdown, and a note
/// under the hand result ("Ready 2/4").
///
/// The offline table has none (no [PokerTableExtras] above it), so it draws
/// exactly as before. An online route puts one above `PokerTableScreen`.
class PokerTableExtras extends InheritedWidget {
  const PokerTableExtras({
    super.key,
    this.banner,
    this.links = const [],
    this.turnDeadline,
    this.turnLimit,
    this.resultNote,
    this.myTurnNote,
    required super.child,
  });

  /// Drawn between the header and the felt (it sizes itself; it may be an
  /// empty box).
  final Widget? banner;

  /// Per seat: the dot to draw, or null for none (bots, empty seats).
  final List<PokerSeatLink?> links;

  /// When the acting seat's turn ends (local clock). The ring is drawn on
  /// the plate that is on turn; null: no ring.
  final DateTime? turnDeadline;

  /// The full turn length, for the fraction left (a full ring if null).
  final Duration? turnLimit;

  /// A line under the hand result, e.g. "Ready 2/4".
  final String? resultNote;

  /// What the action bar says on my turn when I can't act, instead of
  /// "Your turn": e.g. "A bot is playing for you…" (online: away or
  /// disconnected takeover), "Waiting to reconnect…". Null: "Your turn".
  final String? myTurnNote;

  static PokerTableExtras? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PokerTableExtras>();

  PokerSeatLink? linkOf(int seat) =>
      seat >= 0 && seat < links.length ? links[seat] : null;

  @override
  bool updateShouldNotify(PokerTableExtras old) =>
      old.banner != banner ||
      !_sameLinks(old.links, links) ||
      old.turnDeadline != turnDeadline ||
      old.turnLimit != turnLimit ||
      old.resultNote != resultNote ||
      old.myTurnNote != myTurnNote;

  static bool _sameLinks(List<PokerSeatLink?> a, List<PokerSeatLink?> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// The dot on a plate: green filled (connected), grey filled (off), hollow
/// grey ring (unknown). Shape differs too, not only colour.
class PokerLinkDot extends StatelessWidget {
  const PokerLinkDot({super.key, required this.link, this.size = 8});
  final PokerSeatLink link;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: switch (link) {
        PokerSeatLink.on => const Color(0xFF4CC26A),
        PokerSeatLink.off => const Color(0xFF8C7A70),
        PokerSeatLink.unknown => null,
      },
      border: Border.all(
        color: link == PokerSeatLink.unknown
            ? const Color(0xFF8C7A70)
            : const Color(0xFF1E050A),
        width: 1.2,
      ),
    ),
  );
}
