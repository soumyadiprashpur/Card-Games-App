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

  Widget slot(PlayedCard p) {
    final won = p.seat == t.winner;
    return Align(
      alignment: seatSlot(p.seat, h),
      child: Column(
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
      ),
    );
  }

  final revealedHere = v.revealTrick == number && v.revealedBy != null;
  return showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Last trick (trick $number)'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 240,
              height: 210,
              child: Stack(children: [for (final p in t.cards) slot(p)]),
            ),
            const SizedBox(height: 10),
            Text(
              'Won by ${seatRef(t.winner, h)} · '
              '${t.points} ${t.points == 1 ? 'pt' : 'pts'}',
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
                            '${seatRef(v.revealedBy!, h)} played the 7th card'
                      : 'Trump revealed in this trick by '
                            '${seatRef(v.revealedBy!, h)}',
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
          ],
        ),
      ),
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
              opacity: n == 0 ? 0.4 : 1,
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
                          color: Royal.textMuted,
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
