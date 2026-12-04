import 'package:engine_29/engine_29.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import 'felt_layout.dart';
import 'playing_card.dart';
import 'table_ctx.dart';
import 'table_text.dart';
import 'theme.dart';

/// Shows the last completed trick: the four cards by seat, the winner
/// highlighted, the trick points, and a note if trump was revealed in it.
Future<void> showLastTrick(BuildContext context, TableCtx ctx) {
  final v = ctx.view;
  if (v.completedTricks.isEmpty) return Future.value();
  final t = v.completedTricks.last;
  final number = v.completedTricks.length;
  final h = ctx.human;

  Widget seatCard(PlayedCard p) {
    final won = p.seat == t.winner;
    return Column(
      key: ValueKey('last-${p.card.code}'),
      mainAxisSize: MainAxisSize.min,
      children: [
        PlayingCard(
          card: p.card,
          width: 52,
          highlighted: won,
          trump: v.trumpSuit != null && p.card.suit == v.trumpSuit,
        ),
        const SizedBox(height: 2),
        Text(
          ctx.name(p.seat) + (p.seat == t.leader ? ' (led)' : ''),
          style: TextStyle(
            color: won ? Royal.gold : Royal.textSoft,
            fontWeight: won ? FontWeight.w800 : FontWeight.w500,
            fontSize: 13,
          ),
        ),
      ],
    );
  }

  Widget slot(PlayedCard p) =>
      Align(alignment: seatSlot(p.seat, h), child: seatCard(p));

  final revealedHere = v.revealTrick == number && v.revealedBy != null;
  final summary = <Widget>[
    Text(
      trickWonText(t.winner, t.points, h, labels: ctx.labels),
      textAlign: TextAlign.center,
      style: const TextStyle(
        color: Royal.gold,
        fontWeight: FontWeight.w800,
        fontSize: 17,
      ),
    ),
    if (revealedHere)
      Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(
          v.revealForced
              ? 'Trump revealed in this trick: '
                    '${seatRef(v.revealedBy!, h, labels: ctx.labels)} played the 7th card'
              : 'Trump revealed in this trick by '
                    '${seatRef(v.revealedBy!, h, labels: ctx.labels)}',
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white, fontSize: 14),
        ),
      ),
    const SizedBox(height: 8),
    const Text(
      'Card points: J 3 · 9 2 · A 1 · 10 1 (the gold corner number)',
      textAlign: TextAlign.center,
      style: TextStyle(color: Royal.textMuted, fontSize: 12),
    ),
  ];
  // A short (landscape) screen can't fit the cards laid out by seat above
  // the summary: show them in play order in one row, the summary beside.
  final short = MediaQuery.sizeOf(context).height < 500;
  final Widget content = short
      ? Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final p in t.cards)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: seatCard(p),
              ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 210),
              child: Column(mainAxisSize: MainAxisSize.min, children: summary),
            ),
          ],
        )
      : Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 240,
              height: 210,
              child: Stack(children: [for (final p in t.cards) slot(p)]),
            ),
            const SizedBox(height: 10),
            ...summary,
          ],
        );
  return showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      key: const ValueKey('last-trick-dialog'),
      title: Text('Last trick (trick $number)'),
      titlePadding: short ? const EdgeInsets.fromLTRB(24, 16, 24, 0) : null,
      contentPadding: short ? const EdgeInsets.fromLTRB(24, 12, 24, 0) : null,
      insetPadding: short
          ? const EdgeInsets.symmetric(horizontal: 24, vertical: 12)
          : const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
      content: SingleChildScrollView(child: content),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(c),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}

/// A small stack of card backs for the tricks a team has won (×N). Tapping
/// it opens the last-trick viewer.
class WonPile extends StatelessWidget {
  const WonPile({
    super.key,
    required this.ctx,
    required this.team,
    this.cardWidth = 22,
  });

  final TableCtx ctx;
  final int team;
  final double cardWidth;

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    final n = v.completedTricks
        .where((t) => Seats.team(t.winner) == team)
        .length;
    final mine = team == Seats.team(ctx.human);
    final shown = n.clamp(1, 3);
    final w = cardWidth;
    final stack = SizedBox(
      width: w + 4.0 * (shown - 1) + 2,
      height: w * 1.4 + 2,
      child: Stack(
        children: [
          for (var i = 0; i < shown; i++)
            Positioned(
              left: 4.0 * i,
              top: 0,
              child: CardBack(width: w),
            ),
        ],
      ),
    );
    return Semantics(
      button: v.completedTricks.isNotEmpty,
      label:
          '${mine ? 'Your team' : 'Opponents'} won $n ${n == 1 ? 'trick' : 'tricks'}',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: v.completedTricks.isEmpty
            ? null
            : () => showLastTrick(context, ctx),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 1,
            heightFactor: 1,
            child: Opacity(
              opacity: n == 0 ? 0.85 : 1, // still readable at ×0
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  stack,
                  const SizedBox(width: 4),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '×$n',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: 15,
                        ),
                      ),
                      Text(
                        mine ? 'Us' : 'Them',
                        style: const TextStyle(
                          color: Royal.textSoft,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
