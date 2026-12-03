import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../game/game_controller.dart';
import 'last_trick.dart';
import 'table_ctx.dart';
import 'table_text.dart';
import 'theme.dart';
import 'trump_slot.dart';

/// What the human should do now, naming the suit where it matters.
String turnPrompt(TableCtx ctx) {
  final v = ctx.view;
  switch (v.phase) {
    case Phase.auction:
      if (v.highBid == null) return 'Your turn: open at 16 or pass';
      return ctx.human == v.auctionHolder
          ? 'Your turn: hold ${v.highBid} or go higher'
          : 'Your turn: bid higher or pass';
    case Phase.trumpSelect:
      return 'Choose trump above. Only you will know it.';
    case Phase.doubleOpp:
    case Phase.doubleBidTeam:
      return 'Decide on the table above.';
    case Phase.matchEnd:
      return '';
    case Phase.play:
      break;
  }
  final forced = ctx.forcedSeventh;
  if (forced != null) {
    return 'You must reveal and play your 7th card (${cardText(forced.card)})';
  }
  final pair = ctx.canClaimPair
      ? ' You hold K+Q of trump: claim the pair!'
      : '';
  if (v.mustPlayTrump && v.trumpSuit != null) {
    final s = v.trumpSuit!;
    return v.myHand.any((c) => c.suit == s)
        ? 'Trump is ${suitLabel(s)}: you must play a ${suitName(s)} card'
        : 'No ${suitName(s)}: play any card';
  }
  if (v.currentTrick.isEmpty) return 'Your lead: play any card.$pair';
  final led = v.currentTrick.first.card.suit;
  if (ctx.canCallReveal) {
    return "You can't follow ${suitSym(led)}: play any card, or reveal trump";
  }
  if (v.myHand.any((c) => c.suit == led)) {
    return 'Follow ${suitLabel(led)}.$pair';
  }
  return "You can't follow ${suitSym(led)}: play any card.$pair";
}

/// What another seat is doing ("West is playing…").
String waitingText(TableCtx ctx) {
  final v = ctx.view;
  if (ctx.m.awaitingHandAck) return 'Hand over';
  final t = v.turn;
  if (t == null) return '';
  final who = ctx.name(t);
  return switch (v.phase) {
    Phase.auction => '$who is bidding…',
    Phase.trumpSelect => '$who is choosing trump…',
    Phase.doubleOpp => '$who is deciding whether to double…',
    Phase.doubleBidTeam => '$who is deciding whether to redouble…',
    Phase.play => '$who is playing…',
    Phase.matchEnd => '',
  };
}

/// "YOUR TURN" plus the prompt, or "West is playing…".
class StatusLine extends StatelessWidget {
  const StatusLine({super.key, required this.ctx, this.compact = false});
  final TableCtx ctx;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    if (v.phase == Phase.matchEnd) return const SizedBox.shrink();
    final align = compact ? TextAlign.start : TextAlign.center;
    final cross = compact
        ? CrossAxisAlignment.start
        : CrossAxisAlignment.center;
    if (ctx.myTurn) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: cross,
        children: [
          Text(
            'YOUR TURN',
            style: TextStyle(
              color: Royal.gold,
              fontWeight: FontWeight.w900,
              fontSize: compact ? 18 : 20,
              letterSpacing: 1.5,
              height: 1.1,
            ),
          ),
          Text(
            turnPrompt(ctx),
            textAlign: align,
            maxLines: compact ? 4 : 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
              fontSize: 14,
            ),
          ),
        ],
      );
    }
    final sub = v.phase == Phase.play && !ctx.m.awaitingHandAck
        ? 'Trick ${v.trickNumber} of 8'
        : '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: cross,
      children: [
        Text(
          waitingText(ctx),
          textAlign: align,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w600,
            height: 1.3,
          ),
        ),
        Text(
          sub,
          textAlign: align,
          style: const TextStyle(color: Royal.textMuted, fontSize: 13),
        ),
      ],
    );
  }
}

/// Why Skip is (or isn't) available.
String skipReason(TableCtx ctx, bool canSkip) {
  final v = ctx.view;
  if (!canSkip || v.bidder == null) {
    return 'Skip unlocks once the bid is made or can no longer be made.';
  }
  final bidTeam = Seats.team(v.bidder!);
  final mineBid = bidTeam == Seats.team(ctx.human);
  final target = targetFor(
    bid: v.bid!,
    bidder: v.bidder!,
    pairClaimedBy: v.pairClaimedBy,
  );
  final reached = v.cardPoints[bidTeam] >= target;
  return reached
      ? (mineBid
            ? 'Your team reached the bid.'
            : 'Opponents reached their bid.')
      : (mineBid
            ? 'Opponents have enough to stop you.'
            : 'Your team has enough to stop them.');
}

Widget _lastTrickButton(BuildContext context, TableCtx ctx) =>
    OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10),
      ),
      icon: const Icon(Icons.history, size: 18),
      label: const Text('Last trick'),
      onPressed: ctx.view.completedTricks.isEmpty
          ? null
          : () => showLastTrick(context, ctx),
    );

Widget _skipButton(TableCtx ctx, WidgetRef ref) {
  final ctrl = ref.read(gameProvider.notifier);
  final can = ctrl.canSkip;
  return Tooltip(
    message: skipReason(ctx, can),
    child: FilledButton.icon(
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      icon: const Icon(Icons.skip_next, size: 18),
      label: const Text('Skip'),
      onPressed: can && !ctx.busy ? () => ctrl.skipToHandEnd() : null,
    ),
  );
}

/// The Reveal trump / Claim pair button, when legal.
Widget? _middleButton(BuildContext context, WidgetRef ref, TableCtx ctx) {
  if (ctx.canCallReveal) {
    return FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: Royal.gold,
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      icon: const Icon(Icons.visibility),
      label: const Text('Reveal trump'),
      onPressed: ctx.busy ? null : () => confirmReveal(context, ref, ctx),
    );
  }
  if (ctx.canClaimPair) {
    return FilledButton.icon(
      icon: const Icon(Icons.favorite),
      label: const Text('Claim pair'),
      onPressed: ctx.busy
          ? null
          : () => sendMove(context, ref, const ClaimPairMove()),
    );
  }
  return null;
}

/// Fixed row above the hand during play: [Last trick] … [Skip].
class PlayButtons extends ConsumerWidget {
  const PlayButtons({super.key, required this.ctx});
  final TableCtx ctx;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final middle = _middleButton(context, ref, ctx);
    return SizedBox(
      height: 46,
      child: Row(
        children: [
          _lastTrickButton(context, ctx),
          Expanded(
            child: Center(
              child: middle == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: FittedBox(child: middle),
                    ),
            ),
          ),
          _skipButton(ctx, ref),
        ],
      ),
    );
  }
}

/// Landscape: the same actions stacked in a column on the right edge.
class PlayButtonColumn extends ConsumerWidget {
  const PlayButtonColumn({super.key, required this.ctx});
  final TableCtx ctx;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final middle = _middleButton(context, ref, ctx);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (middle != null) ...[
          FittedBox(fit: BoxFit.scaleDown, child: middle),
          const SizedBox(height: 6),
        ],
        _lastTrickButton(context, ctx),
        const SizedBox(height: 6),
        _skipButton(ctx, ref),
      ],
    );
  }
}
