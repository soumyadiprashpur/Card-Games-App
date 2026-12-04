import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../table/table_source.dart';
import 'last_trick.dart';
import 'seat_plate.dart' show TurnDeadlineRing;
import 'table_ctx.dart';
import 'table_text.dart';
import 'theme.dart';
import 'trump_slot.dart';

/// What the human should do now, naming the suit where it matters.
/// ("YOUR TURN" is shown above it, so it doesn't repeat that.)
/// [doubleHere]: the double buttons are right below this prompt (not on
/// the felt), so it asks the question itself.
String turnPrompt(
  TableCtx ctx, {
  bool compact = false,
  bool doubleHere = false,
}) {
  final v = ctx.view;
  switch (v.phase) {
    case Phase.auction:
      if (v.highBid == null) return 'Open the bidding at 16, or pass';
      return ctx.human == v.auctionHolder
          ? 'Hold ${v.highBid}, or bid higher'
          : 'Bid higher, or pass';
    case Phase.trumpSelect:
      return 'Choose trump above: only you will know it';
    case Phase.doubleOpp:
    case Phase.doubleBidTeam:
      if (!compact && !doubleHere) return 'Decide on the table above';
      // Landscape asks in the side rail, with the buttons below.
      return v.phase == Phase.doubleBidTeam
          ? '${ctx.name(v.doubledBy!)} doubled your bid. Redouble?'
          : '${ctx.name(v.bidder!)} bid ${v.bid}. Double it?';
    case Phase.matchEnd:
      return '';
    case Phase.play:
      break;
  }
  final forced = ctx.forcedSeventh;
  if (forced != null) {
    return compact
        ? 'Play your 7th card (${cardText(forced.card)})'
        : 'Reveal and play your 7th card (${cardSpoken(forced.card)})';
  }
  final pair = ctx.canClaimPair
      ? '\nYou hold the K and Q of trump: claim the pair'
      : '';
  if (v.mustPlayTrump && v.trumpSuit != null) {
    final s = v.trumpSuit!;
    if (!v.myHand.any((c) => c.suit == s)) {
      return 'No ${suitName(s)} (trump) left: play any card$pair';
    }
    return compact
        ? 'Trump is ${suitName(s)}: play a ${suitName(s)} card$pair'
        : 'Trump is ${suitName(s)}: you must play a ${suitName(s)} card$pair';
  }
  if (v.currentTrick.isEmpty) return 'Your lead: play any card$pair';
  final led = v.currentTrick.first.card.suit;
  if (ctx.canCallReveal) {
    if (compact) return 'No ${suitName(led)}: discard or reveal';
    return "You can't follow ${suitName(led)}: play any card, or reveal trump";
  }
  if (v.myHand.any((c) => c.suit == led)) {
    return 'Follow ${suitName(led)}$pair';
  }
  return "You can't follow ${suitName(led)}: play any card$pair";
}

/// What another seat is doing ("West is playing…"). When it is my seat's
/// turn but I can't act (online: a bot is playing for me, the connection
/// is down, or my move is on its way), it says that instead.
String waitingText(TableCtx ctx) {
  final v = ctx.view;
  final t = v.turn;
  if (t == null) return '';
  if (t == ctx.human) {
    if (v.phase == Phase.matchEnd) return '';
    final online = ctx.online;
    if (online != null && online.seat(t).botControlled) {
      return 'A bot is playing for you…';
    }
    final link = online?.connection;
    if (link == ConnectionStatus.reconnecting ||
        link == ConnectionStatus.offline) {
      return 'Waiting to reconnect…';
    }
    if (ctx.busy) return 'Sending your move…';
    return 'Your turn…';
  }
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
  const StatusLine({
    super.key,
    required this.ctx,
    this.compact = false,
    this.tight = false,
    this.doubleHere = false,
  });
  final TableCtx ctx;
  final bool compact;

  /// See [turnPrompt].
  final bool doubleHere;

  /// A short landscape rail: at most two single lines ("YOUR TURN · 3/8",
  /// then a one-line hint), so nothing is squeezed or cut.
  final bool tight;

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    if (v.phase == Phase.matchEnd) return const SizedBox.shrink();
    if (tight) return _tight(ctx);
    final align = compact ? TextAlign.start : TextAlign.center;
    final cross = compact
        ? CrossAxisAlignment.start
        : CrossAxisAlignment.center;
    final trickCount = v.phase == Phase.play
        ? Text(
            'Trick ${ctx.trickNumber} of 8',
            textAlign: align,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Royal.textMuted,
              fontSize: 13,
              height: 1.15,
            ),
          )
        : null;
    const promptStyle = TextStyle(
      color: Colors.white,
      fontWeight: FontWeight.w600,
      fontSize: 14,
      height: 1.25,
    );
    final waiting = ctx.collecting ? 'Collecting trick…' : waitingText(ctx);
    if (!compact && v.phase == Phase.play) {
      // A fixed height during play, so the felt above never jumps:
      // ["YOUR TURN"] "Trick N of 8", then two lines for the prompt (or
      // who is playing).
      return SizedBox(
        height: 60,
        child: Column(
          children: [
            SizedBox(
              height: 26,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (ctx.myTurn) ...[
                    Flexible(child: _yourTurn(ctx, compact: false)),
                    const SizedBox(width: 10),
                  ],
                  if (trickCount != null) Flexible(child: trickCount),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: Text(
                  ctx.myTurn ? turnPrompt(ctx) : waiting,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: ctx.myTurn
                      ? promptStyle
                      : promptStyle.copyWith(fontSize: 15),
                ),
              ),
            ),
          ],
        ),
      );
    }
    if (ctx.myTurn) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: cross,
        children: [
          if (compact) ?trickCount,
          _yourTurn(ctx, compact: compact),
          Text(
            turnPrompt(ctx, compact: compact, doubleHere: doubleHere),
            textAlign: align,
            maxLines: compact ? 5 : 2,
            overflow: TextOverflow.ellipsis,
            style: promptStyle,
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: cross,
      children: [
        if (compact) ?trickCount,
        Text(
          waiting,
          textAlign: align,
          style: promptStyle.copyWith(fontSize: 15),
        ),
      ],
    );
  }
}

Widget _tight(TableCtx ctx) {
  final v = ctx.view;
  final waiting = ctx.collecting ? 'Collecting trick…' : waitingText(ctx);
  final doubling = v.phase == Phase.doubleOpp || v.phase == Phase.doubleBidTeam;
  // Doubling buttons say what they do, and the header names the bid.
  final hint = ctx.myTurn && !doubling ? turnPrompt(ctx, compact: true) : '';
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Flexible(
            child: ctx.myTurn
                ? _yourTurn(ctx, compact: true, tight: true)
                : Text(
                    waiting,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                  ),
          ),
          if (v.phase == Phase.play) ...[
            const SizedBox(width: 8),
            Text(
              '${ctx.trickNumber}/8',
              maxLines: 1,
              style: const TextStyle(color: Royal.textMuted, fontSize: 13),
            ),
          ],
        ],
      ),
      if (hint.isNotEmpty)
        Text(
          hint.split('\n').first,
          // During play the rail has room below for a second line.
          maxLines: v.phase == Phase.play ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: 13,
            height: 1.2,
          ),
        ),
    ],
  );
}

/// "YOUR TURN", followed online by my turn countdown (a ring with the
/// seconds left, red for the last 5 s) when the server set a deadline.
/// [tight]: the short landscape rail, where the ring stays within the
/// label's line height.
Widget _yourTurn(TableCtx ctx, {required bool compact, bool tight = false}) {
  final online = ctx.online;
  final deadline = online?.turnDeadline;
  final text = _YourTurnLabel(compact: compact);
  if (deadline == null) return text;
  final d = tight ? 18.0 : (compact ? 20.0 : 24.0);
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Flexible(child: text),
      SizedBox(width: compact ? 6 : 8),
      SizedBox(
        key: const ValueKey('my-turn-countdown'),
        width: d,
        height: d,
        child: TurnDeadlineRing(
          deadline: deadline,
          limit: online?.turnLimit,
          showSeconds: true,
          strokeWidth: compact ? 2 : 3,
        ),
      ),
    ],
  );
}

class _YourTurnLabel extends StatelessWidget {
  const _YourTurnLabel({required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) => Text(
    'YOUR TURN',
    maxLines: 1,
    softWrap: false,
    style: TextStyle(
      color: Royal.gold,
      fontWeight: FontWeight.w900,
      fontSize: compact ? 15 : 20,
      letterSpacing: compact ? 0.8 : 1.5,
      height: 1.1,
    ),
  );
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

Widget _lastTrickButton(
  BuildContext context,
  TableCtx ctx, {
  bool compact = false,
  bool iconOnly = false,
  double height = 48,
}) {
  final open = ctx.view.completedTricks.isEmpty
      ? null
      : () => showLastTrick(context, ctx);
  const label = Text('Last trick', maxLines: 1, softWrap: false);
  if (iconOnly) {
    return Tooltip(
      message: 'Last trick',
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(52, 48),
          padding: EdgeInsets.zero,
        ),
        onPressed: open,
        child: const Icon(Icons.history, size: 22, semanticLabel: 'Last trick'),
      ),
    );
  }
  if (compact) {
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        minimumSize: Size(48, height),
        tapTargetSize: height < 48 ? MaterialTapTargetSize.shrinkWrap : null,
        padding: const EdgeInsets.symmetric(horizontal: 4),
      ),
      onPressed: open,
      child: label,
    );
  }
  return OutlinedButton.icon(
    style: OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 10),
    ),
    icon: const Icon(Icons.history, size: 18),
    label: label,
    onPressed: open,
  );
}

Widget _skipButton(
  TableCtx ctx,
  WidgetRef ref, {
  bool compact = false,
  double height = 48,
}) {
  final can = ctx.model.canSkip;
  // Online, every connected human must agree: "Skip 1/2", disabled after my
  // vote, "Skipping…" while the server plays the hand out.
  final votes = ctx.online?.skip;
  final running = votes?.complete ?? false;
  final voted = votes?.mine ?? false;
  final skip = can && !ctx.busy && !voted && !running
      ? () => ref.read(matchCommandsProvider).skip()
      : null;
  final text = running
      ? 'Skipping…'
      : votes != null && votes.total > 1 && votes.done > 0
      ? 'Skip ${votes.fraction}'
      : 'Skip';
  final message = running
      ? 'Playing the hand out…'
      : voted
      ? 'You voted to skip. Waiting for the others (${votes!.fraction}).'
      : votes != null && votes.total > 1
      ? '${skipReason(ctx, can)} Everyone must agree to skip.'
      : skipReason(ctx, can);
  final label = Text(text, maxLines: 1, softWrap: false);
  return Tooltip(
    key: const ValueKey('skip-button'),
    message: message,
    child: compact
        ? FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: Size(48, height),
              tapTargetSize: height < 48
                  ? MaterialTapTargetSize.shrinkWrap
                  : null,
              padding: const EdgeInsets.symmetric(horizontal: 4),
            ),
            onPressed: skip,
            child: votes == null
                ? label
                : FittedBox(fit: BoxFit.scaleDown, child: label),
          )
        : votes == null
        ? FilledButton.icon(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            icon: const Icon(Icons.skip_next, size: 18),
            label: label,
            onPressed: skip,
          )
        // Online labels are longer ("Skipping…"): capped, and scaled down
        // rather than pushing Last trick off a narrow row.
        : ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 140),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              icon: Icon(voted ? Icons.check : Icons.skip_next, size: 18),
              label: FittedBox(fit: BoxFit.scaleDown, child: label),
              onPressed: skip,
            ),
          ),
  );
}

/// The Reveal trump / Claim pair button, when legal. Always full size
/// (48 dp tall, never scaled down).
Widget? _middleButton(BuildContext context, WidgetRef ref, TableCtx ctx) {
  final style = FilledButton.styleFrom(
    minimumSize: const Size(48, 48),
    padding: const EdgeInsets.symmetric(horizontal: 14),
  );
  if (ctx.canCallReveal) {
    return FilledButton.icon(
      key: const ValueKey('reveal-button'),
      style: style,
      icon: const Icon(Icons.visibility),
      label: const Text('Reveal trump', maxLines: 1, softWrap: false),
      onPressed: ctx.busy ? null : () => confirmReveal(context, ref, ctx),
    );
  }
  if (ctx.canClaimPair) {
    return FilledButton.icon(
      key: const ValueKey('pair-button'),
      style: style,
      icon: const Icon(Icons.favorite),
      label: const Text('Claim pair', maxLines: 1, softWrap: false),
      onPressed: ctx.busy
          ? null
          : () => sendMove(context, ref, const ClaimPairMove()),
    );
  }
  return null;
}

/// Fixed row above the hand during play: [Last trick] … [Skip], with Reveal
/// trump / Claim pair in the middle when legal. On narrow screens Last
/// trick becomes an icon then, so the middle button keeps its full size.
class PlayButtons extends ConsumerWidget {
  const PlayButtons({super.key, required this.ctx});
  final TableCtx ctx;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final middle = _middleButton(context, ref, ctx);
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 380;
        return SizedBox(
          height: 50,
          child: Row(
            children: [
              _lastTrickButton(
                context,
                ctx,
                iconOnly: middle != null && narrow,
              ),
              Expanded(
                child: Center(
                  child: middle == null
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: middle,
                        ),
                ),
              ),
              _skipButton(ctx, ref),
            ],
          ),
        );
      },
    );
  }
}

/// Landscape: the contextual action full width, then both fixed buttons.
class PlayButtonColumn extends ConsumerWidget {
  const PlayButtonColumn({super.key, required this.ctx, this.tight = false});
  final TableCtx ctx;

  /// A short rail: Last trick and Skip are 44 tall (Reveal stays 48).
  final bool tight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final middle = _middleButton(context, ref, ctx);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (middle != null) ...[middle, const SizedBox(height: 4)],
        Row(
          children: [
            Expanded(
              flex: 3,
              child: _lastTrickButton(
                context,
                ctx,
                compact: true,
                height: tight ? 44 : 48,
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              flex: 2,
              child: _skipButton(
                ctx,
                ref,
                compact: true,
                height: tight ? 44 : 48,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
