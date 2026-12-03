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
  Widget build(BuildContext context) => Semantics(
    label: '$label hand points $points',
    excludeSemantics: true,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: end
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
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
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w900,
            fontSize: 24,
            height: 1.1,
          ),
        ),
      ],
    ),
  );
}

/// "You bid 16 ×2 → 20" (up to two lines, never cut off).
class _ContractText extends StatelessWidget {
  const _ContractText({required this.ctx});
  final TableCtx ctx;

  @override
  Widget build(BuildContext context) => Text(
    contractText(ctx.view, ctx.human),
    textAlign: TextAlign.center,
    maxLines: 2,
    style: const TextStyle(
      color: Colors.white,
      fontWeight: FontWeight.w800,
      fontSize: 15,
      height: 1.15,
    ),
  );
}

class _HandLine extends StatelessWidget {
  const _HandLine({required this.ctx});
  final TableCtx ctx;

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    final warn = matchPointText(v, ctx.human);
    return Column(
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
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Royal.gold,
              fontWeight: FontWeight.w900,
              fontSize: 12,
            ),
          ),
      ],
    );
  }
}

IconButton _homeButton(BuildContext context) => IconButton(
  icon: const Icon(Icons.home, color: Royal.gold),
  tooltip: 'Home',
  onPressed: () => context.go('/'),
);

IconButton _rulesButton(BuildContext context) => IconButton(
  icon: const Icon(Icons.menu_book, color: Royal.gold),
  tooltip: 'Rules',
  onPressed: () => context.push('/rules'),
);

/// Portrait header:
/// - [Home] US pts | contract, "Hand N · Easy bots" | pts THEM [Rules];
/// - the sixes either side of the trump chip (full size, never shrunk) and
///   any match-point warning.
class TableHeader extends StatelessWidget {
  const TableHeader({super.key, required this.ctx});
  final TableCtx ctx;

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    final my = Seats.team(ctx.human);
    final warn = matchPointText(v, ctx.human);
    return Container(
      decoration: royalBar(),
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              _homeButton(context),
              _TeamPoints(label: 'US', points: handPoints(v, my)),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _ContractText(ctx: ctx),
                    Text(
                      'Hand ${v.handNumber} · ${ctx.m.difficulty.label} bots',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Royal.textSoft,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              _TeamPoints(
                label: 'THEM',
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
                      TrumpChip(view: v),
                      if (warn != null)
                        Text(
                          warn,
                          textAlign: TextAlign.center,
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
    final compact = MediaQuery.sizeOf(context).width < 800;
    return Container(
      decoration: royalBar(),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          _homeButton(context),
          SixScore(score: v.scores[my], label: 'Us', width: 16),
          const SizedBox(width: 10),
          _TeamPoints(
            label: compact ? 'US' : 'YOUR TEAM',
            points: handPoints(v, my),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _ContractText(ctx: ctx),
                const SizedBox(height: 2),
                TrumpChip(view: v),
              ],
            ),
          ),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: compact ? 112 : 130),
            child: _HandLine(ctx: ctx),
          ),
          const SizedBox(width: 8),
          _TeamPoints(
            label: compact ? 'THEM' : 'OPPONENTS',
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
