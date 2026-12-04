import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../table/table_source.dart';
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
    contractText(ctx.view, ctx.human, labels: ctx.labels),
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

/// "Match point · your team", or nothing.
class _MatchPointLine extends StatelessWidget {
  const _MatchPointLine({required this.ctx});
  final TableCtx ctx;

  @override
  Widget build(BuildContext context) {
    final warn = matchPointText(ctx.view, ctx.human);
    if (warn == null) return const SizedBox.shrink();
    return Text(
      warn,
      textAlign: TextAlign.center,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        color: Royal.gold,
        fontWeight: FontWeight.w900,
        fontSize: 12,
      ),
    );
  }
}

/// "Hand 3 · Easy bots", optionally with the match-point warning below.
/// [canSplit]: where the whole line doesn't fit (a narrow landscape
/// header with "Room 506 314"), the subtitle goes on its own line rather
/// than being cut.
class _HandLine extends StatelessWidget {
  const _HandLine({
    required this.ctx,
    this.withWarning = true,
    this.canSplit = false,
  });
  final TableCtx ctx;
  final bool withWarning;
  final bool canSplit;

  static const _style = TextStyle(
    color: Royal.textSoft,
    fontSize: 13,
    fontWeight: FontWeight.w600,
  );

  static Text _text(String s) => Text(
    s,
    textAlign: TextAlign.center,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: _style,
  );

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    final status = ctx.online?.connection;
    final hand = 'Hand ${v.handNumber}';
    final subtitle = ctx.model.subtitle;
    final full = subtitle.isEmpty ? hand : '$hand · $subtitle';
    final warning = withWarning ? _MatchPointLine(ctx: ctx) : null;
    if (!canSplit || subtitle.isEmpty) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [_withConnection(_text(full), status), ?warning],
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final tp = TextPainter(
          text: TextSpan(
            text: full,
            style: DefaultTextStyle.of(context).style.merge(_style),
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        // The connection dot and its gap take 13.
        final fits = tp.width + (status == null ? 0 : 13) <= box.maxWidth;
        tp.dispose();
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: fits
              ? [_withConnection(_text(full), status), ?warning]
              : [
                  _withConnection(_text(hand), status),
                  _text(subtitle),
                  ?warning,
                ],
        );
      },
    );
  }
}

/// Online only: the hand line followed by the connection dot (app.md
/// §3.1). Offline ([status] null) the line is returned unchanged.
Widget _withConnection(Widget line, ConnectionStatus? status) {
  if (status == null) return line;
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(child: line),
      const SizedBox(width: 4),
      ConnectionDot(status: status),
    ],
  );
}

/// A small dot for my connection: green online, amber slow or
/// reconnecting, grey with no internet. Its label is read out.
class ConnectionDot extends StatelessWidget {
  const ConnectionDot({super.key, required this.status});
  final ConnectionStatus status;

  @override
  Widget build(BuildContext context) => Semantics(
    key: const ValueKey('connection-dot'),
    label: status.label,
    child: Tooltip(
      message: status.label,
      child: Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: switch (status) {
            ConnectionStatus.online => const Color(0xFF4CC26A),
            ConnectionStatus.slow ||
            ConnectionStatus.reconnecting => const Color(0xFFF0B429),
            ConnectionStatus.offline => Royal.textMuted,
          },
          border: Border.all(color: Royal.velvetDark),
        ),
      ),
    ),
  );
}

/// Home (offline) or leave (online): [MatchCommands.leave].
class _HomeButton extends ConsumerWidget {
  const _HomeButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) => IconButton(
    icon: const Icon(Icons.home, color: Royal.gold),
    tooltip: 'Home',
    onPressed: () => ref.read(matchCommandsProvider).leave(context),
  );
}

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
    return Container(
      decoration: royalBar(),
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const _HomeButton(),
              _TeamPoints(label: 'US', points: handPoints(v, my)),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _ContractText(ctx: ctx),
                    _HandLine(ctx: ctx, withWarning: false),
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
                SixScore(
                  score: v.scores[my],
                  label: 'Score',
                  team: 'Us',
                  width: 18,
                ),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TrumpChip(view: v),
                      _MatchPointLine(ctx: ctx),
                    ],
                  ),
                ),
                SixScore(
                  score: v.scores[1 - my],
                  label: 'Score',
                  team: 'Them',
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
          const _HomeButton(),
          SixScore(score: v.scores[my], label: 'Score', team: 'Us', width: 16),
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
            constraints: BoxConstraints(maxWidth: compact ? 136 : 150),
            child: _HandLine(ctx: ctx, canSplit: true),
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
            label: 'Score',
            team: 'Them',
            alignEnd: true,
            width: 16,
          ),
          _rulesButton(context),
        ],
      ),
    );
  }
}
