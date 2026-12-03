import 'package:engine_29/engine_29.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../persistence/saved_match.dart';
import 'six_score.dart';
import 'table_ctx.dart';
import 'table_text.dart';
import 'theme.dart';
import 'trump_slot.dart';

/// Card points the team has in this hand (0 outside play).
int handPoints(SeatView v, int team) =>
    v.phase == Phase.play ? v.cardPoints[team] : 0;

/// "Match point!" when either team is one hand from ±6.
String? matchPointText(SeatView v) =>
    v.scores.any((x) => x.abs() == 5) ? 'Match point!' : null;

class _TeamPoints extends StatelessWidget {
  const _TeamPoints({
    required this.label,
    required this.points,
    this.end = false,
  });
  final String label;
  final int points;
  final bool end;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
    children: [
      Text(
        label,
        maxLines: 1,
        style: const TextStyle(
          color: Royal.textMuted,
          fontWeight: FontWeight.w800,
          fontSize: 12,
          letterSpacing: 0.5,
        ),
      ),
      Text(
        '$points',
        semanticsLabel: '$label hand points $points',
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w900,
          fontSize: 24,
          height: 1.1,
        ),
      ),
    ],
  );
}

class _Contract extends StatelessWidget {
  const _Contract({required this.ctx});
  final TableCtx ctx;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        contractText(ctx.view, ctx.human),
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: 14,
        ),
      ),
      const SizedBox(height: 2),
      TrumpChip(view: ctx.view),
    ],
  );
}

IconButton _homeButton(BuildContext context) => IconButton(
  visualDensity: VisualDensity.compact,
  icon: const Icon(Icons.home, color: Royal.gold),
  tooltip: 'Home',
  onPressed: () => context.go('/'),
);

IconButton _rulesButton(BuildContext context) => IconButton(
  visualDensity: VisualDensity.compact,
  icon: const Icon(Icons.menu_book, color: Royal.gold),
  tooltip: 'Rules',
  onPressed: () => context.push('/rules'),
);

/// Portrait header: [Home] [YOUR TEAM pts | contract + trump chip |
/// pts OPPONENTS] [Rules], then a slim row with the sixes and "Hand N".
class TableHeader extends StatelessWidget {
  const TableHeader({super.key, required this.ctx});
  final TableCtx ctx;

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    final my = Seats.team(ctx.human);
    final warn = matchPointText(v);
    return Container(
      decoration: royalBar(),
      padding: const EdgeInsets.fromLTRB(2, 2, 2, 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              _homeButton(context),
              _TeamPoints(label: 'YOUR TEAM', points: handPoints(v, my)),
              const SizedBox(width: 6),
              Expanded(child: _Contract(ctx: ctx)),
              const SizedBox(width: 6),
              _TeamPoints(
                label: 'OPPONENTS',
                points: handPoints(v, 1 - my),
                end: true,
              ),
              _rulesButton(context),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                SixScore(score: v.scores[my], label: 'Us', width: 18),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Hand ${v.handNumber} · ${ctx.m.difficulty.label} bots',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Royal.textSoft,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (warn != null)
                        Text(
                          warn,
                          style: const TextStyle(
                            color: Royal.gold,
                            fontWeight: FontWeight.w900,
                            fontSize: 12,
                          ),
                        ),
                    ],
                  ),
                ),
                SixScore(
                  score: v.scores[1 - my],
                  label: 'Them',
                  alignEnd: true,
                  width: 18,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Landscape: one thin scoreboard row across the top.
class TableScoreBar extends StatelessWidget {
  const TableScoreBar({super.key, required this.ctx});
  final TableCtx ctx;

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    final my = Seats.team(ctx.human);
    final warn = matchPointText(v);
    return Container(
      decoration: royalBar(),
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
      child: Row(
        children: [
          _homeButton(context),
          SixScore(score: v.scores[my], label: 'Us', width: 16),
          const SizedBox(width: 10),
          _TeamPoints(label: 'YOUR TEAM', points: handPoints(v, my)),
          const SizedBox(width: 8),
          Expanded(flex: 3, child: _Contract(ctx: ctx)),
          Flexible(
            flex: 2,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Hand ${v.handNumber} · ${ctx.m.difficulty.label} bots',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Royal.textSoft, fontSize: 12),
                ),
                if (warn != null)
                  Text(
                    warn,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Royal.gold,
                      fontWeight: FontWeight.w900,
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _TeamPoints(
            label: 'OPPONENTS',
            points: handPoints(v, 1 - my),
            end: true,
          ),
          const SizedBox(width: 10),
          SixScore(
            score: v.scores[1 - my],
            label: 'Them',
            alignEnd: true,
            width: 16,
          ),
          _rulesButton(context),
        ],
      ),
    );
  }
}
