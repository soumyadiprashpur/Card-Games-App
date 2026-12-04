import 'dart:async';
import 'dart:math' as math;

import 'package:engine_29/engine_29.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide Card;

import '../table/table_source.dart';
import 'bid_controls.dart';
import 'felt_layout.dart';
import 'hand_view.dart';
import 'last_trick.dart';
import 'online_banners.dart';
import 'result_panels.dart';
import 'seat_plate.dart';
import 'table_actions.dart';
import 'table_ctx.dart';
import 'table_header.dart';
import 'table_text.dart';
import 'theme.dart';
import 'trick_area.dart';
import 'trump_picker.dart';
import 'trump_slot.dart';

/// How long the finished table stays up after the last trick is collected
/// when the bidder's 7th card was played face up (a forced reveal) in
/// trick 8, so the reveal banner and the flip are seen before the hand
/// result covers them (audit U7). A called reveal already gets its own
/// pause before the next card, so it needs no hold.
const lastTrickRevealHold = Duration(milliseconds: 1500);

class TableScreen extends ConsumerStatefulWidget {
  const TableScreen({super.key});

  @override
  ConsumerState<TableScreen> createState() => _TableScreenState();
}

class _TableScreenState extends ConsumerState<TableScreen> {
  /// The finished-hand table shown during [lastTrickRevealHold].
  SeatView? _held;

  /// Keeps the trump picker (and its selection) when the phone rotates and
  /// the table switches between the portrait and landscape layouts.
  final _pickerKey = GlobalKey(debugLabel: 'trump-picker');
  Timer? _holdTimer;

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  void _onModel(TableModel? prev, TableModel next) {
    final was = prev != null && prev.collecting ? prev.view : null;
    final r = next.view?.lastHandResult;
    if (was == null || next.collecting || next.view == null) return;
    if (!next.awaitingHandAck || r == null || r.handNumber != was.handNumber) {
      return;
    }
    if (r.revealTrick != 8 || !next.handResultRevealForced) return;
    _holdTimer?.cancel();
    setState(() => _held = was);
    _holdTimer = Timer(lastTrickRevealHold, () {
      if (mounted) setState(() => _held = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(tableModelProvider, _onModel);
    final model = ref.watch(tableModelProvider);
    if (model.view == null) {
      return Scaffold(
        body: SafeArea(
          child: Column(
            children: [
              ErrorBanner(error: model.error),
              Expanded(
                child: Center(
                  child: FilledButton(
                    onPressed: () =>
                        ref.read(matchCommandsProvider).leave(context),
                    child: const Text('Home'),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final held = _held != null && model.awaitingHandAck ? _held : null;
    final ctx = TableCtx(model, held: held);
    final view = ctx.view;
    final Widget body;
    if (!ctx.collecting && model.awaitingHandAck) {
      body = HandResultPanel(model: model);
    } else if (held == null && model.matchOver) {
      body = MatchResultPanel(model: model);
    } else {
      body = LayoutBuilder(
        builder: (context, box) {
          final landscape = box.maxWidth > box.maxHeight * 1.15;
          return Stack(
            children: [
              landscape
                  ? _LandscapeTable(
                      ctx: ctx,
                      height: box.maxHeight,
                      pickerKey: _pickerKey,
                    )
                  : _PortraitTable(
                      ctx: ctx,
                      height: box.maxHeight,
                      pickerKey: _pickerKey,
                    ),
              RevealBanner(
                view: view,
                human: ctx.human,
                labels: ctx.labels,
                // Over the score bar, so it never hides trick cards or
                // seats (the trump chip there says the same thing).
                alignment: Alignment.topCenter,
                compact: landscape ? box.maxHeight < 400 : box.maxHeight < 640,
              ),
            ],
          );
        },
      );
    }
    return Scaffold(
      backgroundColor: Royal.velvet,
      body: SafeArea(
        child: Column(
          children: [
            // Offline: just the error banner. Online: one banner by
            // priority (reconnecting, error, "I'm back", ...).
            OnlineBannerSlot(
              model: model,
              errorBanner: (e) => ErrorBanner(error: e),
            ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

/// "Something went wrong" with a Retry button, while the controller reports
/// an error (a failed save or bot move).
class ErrorBanner extends ConsumerWidget {
  const ErrorBanner({super.key, required this.error});
  final String? error;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final error = this.error;
    if (error == null) return const SizedBox.shrink();
    return Material(
      color: Royal.cream,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
        child: Row(
          children: [
            const Icon(Icons.error_outline, color: Royal.velvetDark),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                error, // already a friendly sentence
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Royal.velvetDark,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ),
            const SizedBox(width: 6),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Royal.velvetDark,
                foregroundColor: Royal.gold,
              ),
              onPressed: () => ref.read(matchCommandsProvider).retry(),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Whether the human must decide on a double or redouble now.
bool _doubling(TableCtx ctx) =>
    ctx.myTurn &&
    (ctx.view.phase == Phase.doubleOpp ||
        ctx.view.phase == Phase.doubleBidTeam);

/// The bottom bar glows gold while it is the human's turn.
BoxDecoration _handBar(bool glow) => BoxDecoration(
  color: Royal.velvetDark,
  border: Border(
    top: BorderSide(color: glow ? Royal.gold : Royal.trim, width: glow ? 3 : 2),
  ),
  boxShadow: glow
      ? const [
          BoxShadow(color: Royal.goldGlow, blurRadius: 14, spreadRadius: 1),
        ]
      : null,
);

// ------------------------------------------------------------------ layouts

class _PortraitTable extends StatelessWidget {
  const _PortraitTable({
    required this.ctx,
    required this.height,
    required this.pickerKey,
  });
  final TableCtx ctx;
  final double height;
  final GlobalKey pickerKey;

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    // Short screens get smaller hand cards so the felt keeps room (U12).
    final maxCard = height < 700 ? 60.0 : (height < 780 ? 76.0 : 90.0);
    // A short portrait felt has no room for the double prompt between the
    // seats and the TRUMP slot: ask in the bottom panel instead.
    final doubleInPanel = height < 700 && _doubling(ctx);
    return Column(
      children: [
        TableHeader(ctx: ctx),
        Expanded(
          child: ctx.choosingTrump
              ? _PickerPane(ctx: ctx, landscape: false, pickerKey: pickerKey)
              : _Felt(
                  ctx: ctx,
                  landscape: false,
                  doubleElsewhere: doubleInPanel,
                ),
        ),
        Container(
          width: double.infinity,
          decoration: _handBar(ctx.myTurn),
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              StatusLine(ctx: ctx, doubleHere: doubleInPanel),
              if (doubleInPanel) ...[
                const SizedBox(height: 6),
                DoublePrompt(ctx: ctx, compact: true, inRow: true),
                const SizedBox(height: 2),
              ],
              if (v.phase == Phase.play) ...[
                const SizedBox(height: 4),
                PlayButtons(ctx: ctx),
                // Playable cards lift a little; keep them off the buttons.
                const SizedBox(height: 4),
              ],
              if (v.phase == Phase.auction && ctx.myTurn) ...[
                const SizedBox(height: 6),
                BidControls(key: ValueKey(v.stateVersion), ctx: ctx),
              ],
              // A very short screen (a small phone after its system bars)
              // fans the hand in one overlapping row, so the felt keeps
              // room for a readable trick beside the TRUMP slot.
              height < 620
                  ? HandView(ctx: ctx, landscape: true, landscapeCardWidth: 64)
                  : HandView(ctx: ctx, maxCardWidth: maxCard),
            ],
          ),
        ),
      ],
    );
  }
}

class _LandscapeTable extends StatelessWidget {
  const _LandscapeTable({
    required this.ctx,
    required this.height,
    required this.pickerKey,
  });
  final TableCtx ctx;
  final double height;
  final GlobalKey pickerKey;

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    final cardW = (height * 0.17).clamp(44.0, 70.0);
    // A short phone (740x336 minus its system bars): the rail keeps its
    // status to two single lines.
    final tight = height < 320;
    return Column(
      children: [
        TableScoreBar(ctx: ctx),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ctx.choosingTrump
                    ? _PickerPane(
                        ctx: ctx,
                        landscape: true,
                        pickerKey: pickerKey,
                      )
                    : _Felt(ctx: ctx, landscape: true, doubleElsewhere: true),
              ),
              if (!ctx.choosingTrump)
                Container(
                  width: 184,
                  decoration: const BoxDecoration(
                    color: Royal.velvetDark,
                    border: Border(
                      left: BorderSide(color: Royal.trim, width: 2),
                    ),
                  ),
                  // Tight vertical padding: the 740×336 panel must fit
                  // the prompt plus Reveal trump, Last trick and Skip.
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                  child: v.phase == Phase.play
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: SingleChildScrollView(
                                child: StatusLine(
                                  ctx: ctx,
                                  compact: true,
                                  tight: tight,
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                            PlayButtonColumn(ctx: ctx, tight: tight),
                          ],
                        )
                      // The controls stay pinned and fully visible; only
                      // a long prompt above them may scroll.
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Flexible(
                              child: SingleChildScrollView(
                                child: StatusLine(
                                  ctx: ctx,
                                  compact: true,
                                  tight: tight,
                                ),
                              ),
                            ),
                            if (v.phase == Phase.auction && ctx.myTurn) ...[
                              SizedBox(height: tight ? 4 : 8),
                              BidControls(
                                key: ValueKey(v.stateVersion),
                                ctx: ctx,
                                compact: true,
                              ),
                            ],
                            // Landscape asks about doubling here, so the felt
                            // (and its TRUMP slot) stays uncovered.
                            if (_doubling(ctx)) ...[
                              const SizedBox(height: 8),
                              DoublePrompt(ctx: ctx, compact: true),
                            ],
                          ],
                        ),
                ),
            ],
          ),
        ),
        Container(
          width: double.infinity,
          decoration: _handBar(ctx.myTurn),
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
          child: HandView(ctx: ctx, landscape: true, landscapeCardWidth: cardW),
        ),
      ],
    );
  }
}

class _PickerPane extends ConsumerWidget {
  const _PickerPane({
    required this.ctx,
    required this.landscape,
    required this.pickerKey,
  });
  final TableCtx ctx;
  final bool landscape;
  final GlobalKey pickerKey;

  static const _maxWidth = 600.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final picker = Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      // Landscape: near the top, so no big empty band opens above the
      // title. Portrait: centred, so the spare height is shared above and
      // below instead of leaving one wide band over the hand.
      child: Align(
        alignment: landscape ? const Alignment(0, -0.7) : Alignment.center,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _maxWidth),
          child: TrumpPicker(
            key: pickerKey,
            hand: ctx.view.myHand,
            landscape: landscape,
            onConfirm: ctx.busy
                ? (_) {}
                : (c) => sendMove(context, ref, ChooseTrumpMove(c)),
          ),
        ),
      ),
    );
    final deadline = ctx.online?.turnDeadline;
    // Portrait shows the countdown by YOUR TURN below; landscape has no
    // side rail while choosing, so it goes in the pane's corner when the
    // margin beside the picker has room for it.
    if (!landscape || deadline == null) return picker;
    return LayoutBuilder(
      builder: (context, box) {
        final margin = (box.maxWidth - 24 - _maxWidth) / 2;
        if (margin < 34) return picker;
        return Stack(
          children: [
            Positioned.fill(child: picker),
            Positioned(
              top: 8,
              right: 6,
              child: SizedBox(
                key: const ValueKey('my-turn-countdown'),
                width: 28,
                height: 28,
                child: TurnDeadlineRing(
                  deadline: deadline,
                  limit: ctx.online?.turnLimit,
                  showSeconds: true,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

// --------------------------------------------------------------------- felt

/// The velvet table: the partner's plate at the top, the side plates with
/// the won-trick piles (left) and the TRUMP slot (right) beneath them, and
/// the trick (or the auction box) in the middle. [FeltLayout] places them
/// from their measured sizes so nothing overlaps.
class _Felt extends ConsumerWidget {
  const _Felt({
    required this.ctx,
    required this.landscape,
    this.doubleElsewhere = false,
  });

  /// The double prompt is asked in a side rail or the bottom panel.
  final bool doubleElsewhere;
  final TableCtx ctx;
  final bool landscape;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final h = ctx.human;
    final v = ctx.view;
    final play = v.phase == Phase.play;
    final onCollected = ref.watch(trickCollectedProvider);
    final hasSlot = v.bidder != null && v.phase != Phase.auction;

    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          colors: [Royal.feltLight, Royal.velvet],
          radius: 0.9,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: LayoutBuilder(
          builder: (context, box) {
            // A short portrait felt can't stack a plate above a tall TRUMP
            // slot: put the captions beside the card instead.
            final slotHorizontal = landscape || !play || box.maxHeight < 236;
            final slotW = slotHorizontal
                ? 44.0
                : (box.maxWidth < 380 ? 48.0 : 56.0);
            Widget center;
            switch (v.phase) {
              // Boxes keep their text at full size; a felt too short for one
              // scrolls it rather than shrinking it (audit N10).
              case Phase.auction:
                center = SingleChildScrollView(child: _AuctionBox(ctx: ctx));
              case Phase.play:
                // The layout gives the trick a square box of
                // trickSpan × card width.
                center = LayoutBuilder(
                  builder: (context, b) => TrickArea(
                    currentTrick: v.currentTrick,
                    collectingTrick:
                        ctx.collecting && v.completedTricks.isNotEmpty
                        ? v.completedTricks.last
                        : null,
                    slotOf: (seat) => seatSlot(seat, h),
                    exitOf: (seat) => seatExit(seat, h),
                    cardWidth: b.maxWidth / trickSpan,
                    trumpSuit: v.trumpSuit,
                    wonText: (t) =>
                        trickWonText(t.winner, t.points, h, labels: ctx.labels),
                    onCollected: onCollected,
                  ),
                );
              case Phase.doubleOpp:
              case Phase.doubleBidTeam:
                center = doubleElsewhere && ctx.myTurn
                    ? const SizedBox.shrink() // asked in the side rail
                    : SingleChildScrollView(
                        child: ctx.myTurn
                            ? DoublePrompt(ctx: ctx)
                            : _InfoBox(text: waitingText(ctx)),
                      );
              case Phase.trumpSelect:
              case Phase.matchEnd:
                center = SingleChildScrollView(
                  child: _InfoBox(text: waitingText(ctx)),
                );
            }
            final myCall = v.phase == Phase.auction ? lastCallText(v, h) : null;
            return FeltLayout(
              play: play,
              slotCardWidth: slotW,
              slotHorizontal: slotHorizontal,
              minTrickCard: landscape
                  ? FeltLayout.defaultMinTrickCard
                  : FeltLayout.portraitMinTrickCard,
              partner: SeatPlate(
                seat: Seats.partner(h),
                ctx: ctx,
                compact: true,
              ),
              // On a short felt the side plates put the avatar beside the
              // name, so they are low enough to leave the TRUMP slot room.
              left: SeatPlate(
                seat: (h + 3) % 4,
                ctx: ctx,
                compact: landscape || box.maxHeight < 260,
              ),
              right: SeatPlate(
                seat: Seats.next(h),
                ctx: ctx,
                compact: landscape || box.maxHeight < 260,
              ),
              piles: play
                  ? Flex(
                      direction: landscape ? Axis.horizontal : Axis.vertical,
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        WonPile(ctx: ctx, team: Seats.team(h)),
                        WonPile(ctx: ctx, team: 1 - Seats.team(h)),
                      ],
                    )
                  : null,
              you: myCall == null
                  ? null
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'You',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                        BidBubble(text: myCall),
                      ],
                    ),
              slot: hasSlot
                  ? TrumpSlot(
                      key: const ValueKey('trump-slot'),
                      ctx: ctx,
                      cardWidth: slotW,
                      horizontal: slotHorizontal,
                      // Landscape has room for one-line captions. A short
                      // portrait felt keeps the slot narrow so it stays
                      // clear of the trick's bottom card (its captions may
                      // wrap to two lines there).
                      maxWidth: landscape || !play
                          ? math.min(200, box.maxWidth * 0.56)
                          : 150,
                    )
                  : null,
              center: center,
            );
          },
        ),
      ),
    );
  }
}

class _InfoBox extends StatelessWidget {
  const _InfoBox({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty) return const SizedBox.shrink();
    return Container(
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Royal.feltShade,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Royal.goldLine),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.white, fontSize: 15),
      ),
    );
  }
}

/// The auction in the middle of the felt: the high bid and who is duelling.
class _AuctionBox extends StatelessWidget {
  const _AuctionBox({required this.ctx});
  final TableCtx ctx;

  @override
  Widget build(BuildContext context) {
    final v = ctx.view;
    final holder = v.auctionHolder;
    final challenger = v.auctionChallenger;
    final duel = holder != null && challenger != null
        ? '${ctx.name(holder)} vs ${ctx.name(challenger)}'
        : (v.turn == null ? '' : 'Waiting for ${ctx.name(v.turn!)}');
    return Container(
      constraints: const BoxConstraints(maxWidth: 340),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Royal.feltShade,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Royal.goldLineStrong),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'BIDDING',
            style: TextStyle(
              color: Royal.textMuted,
              fontWeight: FontWeight.w800,
              fontSize: 12,
              letterSpacing: 1,
            ),
          ),
          Text(
            v.highBid == null
                ? 'No bids yet'
                : 'High bid ${v.highBid} · ${ctx.name(v.highBidder!)}',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w900,
              fontSize: 18,
            ),
          ),
          if (duel.isNotEmpty)
            Text(
              duel,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Royal.textSoft, fontSize: 14),
            ),
        ],
      ),
    );
  }
}
